#!/usr/bin/env python3
# Copyright (c) 2021 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

import io
import logging
import zipfile
from abc import ABC
from typing import List, Optional, Tuple, cast

from google.cloud import storage

from config import (CHROME_SIGNED_ARTIFACT_PATH, CHROME_SIGNED_BUCKET,
                    LOCAL_BUCKET)
from pipelines import CONTINUE_SEARCH, DOES_NOT_EXIST, BaseProvider, Pipeline
from versions import get_version_from_revision

ZIP_BASE_DIR = (
    "devtools-frontend/gen/third_party/devtools-frontend/src/front_end/")


class BaseFileProvider(BaseProvider[Tuple[str, str], bytes], ABC):
  """File providers expect a str tuple (revision, filename), and return a bytes
  content (the file)."""


class LocalBucketProvider(BaseFileProvider):
  """Retrieve and store files from and to a local (cache) bucket."""

  def __init__(self):
    self.local_bucket = storage.Client().get_bucket(LOCAL_BUCKET)

  def get_local_path(self, revision, filename):
    """Return the storage path for a given file within the local bucket."""
    return f"extracted/{revision}/{filename}"

  def retrieve(self, params):
    # Retrieve blob content from local bucket
    path = self.get_local_path(*params)
    blob = self.local_bucket.get_blob(path)

    if not blob:
      return CONTINUE_SEARCH

    return cast(bytes, blob.download_as_bytes())

  def process_response(self, provider, params, content):
    # Save file content on local bucket
    if provider == self:
      return

    if content is None:
      return

    path = self.get_local_path(*params)
    blob = self.local_bucket.blob(path)
    blob.upload_from_string(content)


class ChromeSignedBucketProvider(BaseFileProvider):

  def __init__(self):
    self.remote_bucket = storage.Client().get_bucket(CHROME_SIGNED_BUCKET)

  def retrieve(self, params):
    revision, name = params

    # Retrieve version for provided revision
    version = get_version_from_revision(revision)
    if not version:
      logging.info(
          "Requested file %s for revison %s, but no version can be determined",
          name, revision)
      return CONTINUE_SEARCH

    # Retrieve zip archive
    blob = self.remote_bucket.get_blob(CHROME_SIGNED_ARTIFACT_PATH % version)
    if not blob:
      logging.warn(
          "Requested file %s for version %s, but devtools-frontend.zip does "
          "not exist", name, version)
      return CONTINUE_SEARCH

    # Extract requested file
    content = blob.download_as_bytes()
    with io.BytesIO(content) as zip_bytes, \
        zipfile.ZipFile(zip_bytes) as zip_file:
      path = f"{ZIP_BASE_DIR}{name}"

      # We do not sanitize the path, since the zipfile library validates the
      # existence of the path by looking up the exact string in the archive's
      # table of contents.
      try:
        return zip_file.read(path)
      except KeyError:  # If the requested file does not exist
        logging.info(
            "Requested file %s for version %s, but file does not "
            "exist in devtools-frontend.zip", name, version)
        return DOES_NOT_EXIST


# The order is important since the next provider will only be requested if the
# current provider cannot find a matching file. Providers at the top are less
# complete but have a lower latency. We use a lazy init approach to avoid call-
# outs when starting the app.

_PIPELINE = None


def get_pipeline() -> Pipeline[Tuple[str, str], bytes]:
  global _PIPELINE
  if _PIPELINE is None:
    _PIPELINE = Pipeline[Tuple[str, str], bytes]([
        LocalBucketProvider(),
        ChromeSignedBucketProvider(),
    ])
  return _PIPELINE


def get_file(revision: str, filename: str) -> Optional[bytes]:
  """Return the content of a file for a specific revision.

  Args:
    revision (str): Chrome revision <major.minor.build.patch>
    filename (str): filepath without starting slash /

  Returns:
    Optional[bytes]: File content or None if no file was retrieved
  """
  params = revision, filename
  return get_pipeline().retrieve(params)
