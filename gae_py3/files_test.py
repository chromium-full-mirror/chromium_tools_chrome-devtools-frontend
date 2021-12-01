#!/usr/bin/env python3
# Copyright (c) 2021 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

import io
import sys
import zipfile
from unittest import TestCase, mock

import pytest

import files
from config import CHROME_SIGNED_ARTIFACT_PATH
from mocks.google_cloud_storage import MockedBlob, MockedBucket

C = files.CONTINUE_SEARCH
D = files.DOES_NOT_EXIST

VERSION = "1.1.1.1"
REVISION = "1b8b78f5838ed0b1c69bb4e51ea0252171854915"

VALID_FILE_A = "valid-A"
VALID_FILE_B = "valid-B"
INVALID_FILE_1 = "invalid-1"
INVALID_FILE_2 = "invalid-2"

SAMPLE_CONTENT = b"sample-content"


def get_version_from_revision(revision):
  if revision == REVISION:
    return VERSION

  return None


class LocalBucketProviderTest(TestCase):

  def get_provider(self, initial_blobs=None):
    provider = files.LocalBucketProvider()
    provider.local_bucket = MockedBucket(initial_blobs)
    return provider

  @mock.patch("files.storage")
  def test_retrieve_existing_file(self, *mocks):  # pylint: disable=W0613
    provider = self.get_provider({
        f"extracted/{REVISION}/{VALID_FILE_A}":
            MockedBlob.from_content(SAMPLE_CONTENT),
    })
    self.assertEqual(
        provider.retrieve((REVISION, VALID_FILE_A)), SAMPLE_CONTENT)

  @mock.patch("files.storage")
  def test_retrieve_invalid_file(self, *mocks):  # pylint: disable=W0613
    provider = self.get_provider()
    self.assertEqual(provider.retrieve((REVISION, INVALID_FILE_1)), C)

  @mock.patch("files.storage")
  def test_process_response(self, *mocks):  # pylint: disable=W0613
    provider = self.get_provider()

    # File is CACHED if returned by ANOTHER provider
    provider.process_response(None, (REVISION, VALID_FILE_A), SAMPLE_CONTENT)
    self.assertEqual(
        provider.retrieve((REVISION, VALID_FILE_A)), SAMPLE_CONTENT)

    # Response None is NOT CACHED
    provider.process_response(None, (REVISION, VALID_FILE_B), None)
    self.assertEqual(provider.retrieve((REVISION, VALID_FILE_B)), C)


class ChromeSignedBucketProviderTest(TestCase):

  def get_provider(self, initial_blobs=None):
    provider = files.ChromeSignedBucketProvider()
    provider.remote_bucket = MockedBucket(initial_blobs)
    return provider

  @mock.patch(
      "files.get_version_from_revision", side_effect=get_version_from_revision)
  @mock.patch("files.storage")
  def test_retrieve(self, *mocks):  # pylint: disable=W0613
    # Create mock zip file
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "a") as zip_file:
      zip_file.writestr(f"{files.ZIP_BASE_DIR}{VALID_FILE_A}", SAMPLE_CONTENT)

    # Generate provider
    provider = self.get_provider({
        CHROME_SIGNED_ARTIFACT_PATH % VERSION:
            MockedBlob.from_content(buffer.getvalue()),
    })

    # Happy path
    self.assertEqual(
        provider.retrieve((REVISION, VALID_FILE_A)), SAMPLE_CONTENT)

    # File does not exist in archive
    self.assertEqual(provider.retrieve((REVISION, INVALID_FILE_1)), D)

    # Archive does not exist in bucket
    self.assertEqual(provider.retrieve(("42.1.1.1", VALID_FILE_A)), C)


if __name__ == "__main__":
  sys.exit(pytest.main([__file__]))
