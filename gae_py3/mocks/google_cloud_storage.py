#!/usr/bin/env python3
# Copyright (c) 2021 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

from typing import Optional, Union


class MockedBlob:

  def __init__(self, bucket: Optional['MockedBucket'],
               blob_name: Optional[str]):
    self.bucket = bucket
    self.blob_name = blob_name
    self.byte_content = None

  @classmethod
  def from_content(cls, byte_content: bytes) -> 'MockedBlob':
    blob = cls(None, None)
    blob.byte_content = byte_content
    return blob

  def upload_from_string(self, content: Union[str, bytes]) -> None:
    if isinstance(content, str):
      content = content.encode("utf-8")

    self.byte_content = content
    self.bucket.blobs[self.blob_name] = self

  def download_as_bytes(self) -> bytes:
    return self.byte_content


class MockedBucket:

  def __init__(self, initial_blobs=None):
    self.blobs = initial_blobs or {}

  def get_blob(self, blob_name: str) -> Optional[MockedBlob]:
    return self.blobs.get(blob_name)

  def blob(self, name: str) -> MockedBlob:
    return MockedBlob(self, name)
