#!/usr/bin/env python3
# Copyright (c) 2021 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

import io
import logging
import re
import zipfile
from abc import ABC, abstractmethod
from typing import List, Optional, Tuple, cast

from google.cloud import storage

from config import (CHROME_SIGNED_ARTIFACT_PATH, CHROME_SIGNED_BUCKET,
                    CHROME_SIGNED_ZIP_BASE_DIR, LEGACY_BUCKET, LOCAL_BUCKET)
from pipelines import CONTINUE_SEARCH, DOES_NOT_EXIST, BaseProvider, Pipeline
from versions import get_version_from_revision

ZIP_BASE_DIR = (
    "devtools-frontend/gen/third_party/devtools-frontend/src/front_end/")


class BaseFileProvider(BaseProvider[Tuple[str, str], bytes], ABC):
  """File providers expect a str tuple (revision, filename), and return a bytes
  content (the file)."""

  @abstractmethod
  def get_bucketname(self):
    pass

  def get_storage_client(self):
    return storage.Client()

  def __init__(self):
    self.bucket = self.get_storage_client().bucket(self.get_bucketname())


class LocalBucketProvider(BaseFileProvider):
  """Retrieve and store files from and to a local (cache) bucket."""

  def get_bucketname(self):
    return LOCAL_BUCKET

  def get_local_path(self, revision, filename):
    """Return the storage path for a given file within the local bucket."""
    return f"extracted/{revision}/{filename}"

  def retrieve(self, params):
    # Retrieve blob content from local bucket
    path = self.get_local_path(*params)
    blob = self.bucket.get_blob(path)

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
    blob = self.bucket.blob(path)
    blob.upload_from_string(content)


class ZipFileProvider(BaseFileProvider, ABC):

  @abstractmethod
  def get_blobname(self, revision, version):
    pass

  def is_active(self, major_version):  # pylint: disable=W0613
    return True

  def get_zip_base_dir(self):
    return ''

  def extract_from_zip_blob(self, blobname, filename):
    # Retrieve zip archive
    blob = self.bucket.get_blob(blobname)
    if not blob:
      logging.warning("Requested file %s, but the archive %s does not exist",
                      filename, blobname)
      return CONTINUE_SEARCH

    # Extract requested file
    content = blob.download_as_bytes()
    with io.BytesIO(content) as zip_bytes, \
        zipfile.ZipFile(zip_bytes) as zip_file:
      path = f"{self.get_zip_base_dir()}{filename}"

      # We do not sanitize the path, since the zipfile library validates the
      # existence of the path by looking up the exact string in the archive's
      # table of contents.
      try:
        return zip_file.read(path)
      except KeyError:  # If the requested file does not exist
        logging.info("Requested file %s, but file does not exist in %s",
                     filename, blobname)
        return DOES_NOT_EXIST

  def retrieve(self, params):
    revision, name = params

    version = get_version_from_revision(revision)
    if version is None:
      return CONTINUE_SEARCH

    major = int(version.split(".")[0])
    if not self.is_active(major):
      return CONTINUE_SEARCH

    blobname = self.get_blobname(revision, version)
    if blobname is None:
      return CONTINUE_SEARCH

    return self.extract_from_zip_blob(blobname, name)


class ChromeSignedProvider(ZipFileProvider):
  """Retrieve devtools-frontend.zip artifacts from chrome's signed binary
  bucket.

  Artifacts are available from chrome's signed bucket for M100 and
  later.
  """

  def get_bucketname(self):
    return CHROME_SIGNED_BUCKET

  def get_zip_base_dir(self):
    return CHROME_SIGNED_ZIP_BASE_DIR

  def is_active(self, major_version):
    return major_version >= 100

  def get_blobname(self, revision, version):  # pylint: disable=W0613
    if version is None:
      return None

    return CHROME_SIGNED_ARTIFACT_PATH % version


class LegacyM99Provider(ZipFileProvider):
  """Retrieve devtools-frontend.zip artifacts for legacy revisions.

  Artifacts have been uploaded to the local bucket till M99. This
  provider supports requests for the 40-digit revision format only.
  """

  LEGACY_M99_REVS_PATH = "revs/@%s"
  LEGACY_M99_ZIPS_PATH = "zips/%s.zip"

  def get_storage_client(self):
    return storage.Client.create_anonymous_client()

  def get_bucketname(self):
    return LEGACY_BUCKET

  def is_active(self, major_version):
    return major_version <= 99

  def get_meta_filename(self, revision, version):  # pylint: disable=W0613
    return self.LEGACY_M99_REVS_PATH % revision

  def get_blobname(self, revision, version):
    meta_filename = self.get_meta_filename(revision, version)
    meta_blob = self.bucket.get_blob(meta_filename)
    if not meta_blob:
      logging.warning("Requested file %s does not exist", meta_filename)
      return None

    zip_file_name = meta_blob.download_as_bytes().decode("utf-8").strip(' \t\n')

    return self.LEGACY_M99_ZIPS_PATH % zip_file_name


class LegacyM99ShortRevisionProvider(LegacyM99Provider):
  """Retrieve devtools-frontend.zip artifacts for 6-digit revisions.

  Initial chrome revisions have been identified by using the first 6
  digits only. This provider serves artifacts for those revisions.
  """

  def retrieve(self, params):
    revision, name = params

    if len(revision) != 6:
      return CONTINUE_SEARCH

    blobname = self.get_blobname(revision, None)
    if not blobname:
      return CONTINUE_SEARCH

    return self.extract_from_zip_blob(blobname, name)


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
        ChromeSignedProvider(),
        LegacyM99Provider(),
        LegacyM99ShortRevisionProvider(),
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
