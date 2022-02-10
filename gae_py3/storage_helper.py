#!/usr/bin/env python3
# Copyright (c) 2022 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

from typing import Optional

from google.api_core.exceptions import NotFound
from google.cloud.storage import Bucket


def download_blob(bucket: Bucket, blobname: str) -> Optional[bytes]:
  try:
    return bucket.blob(blobname).download_as_bytes()
  except NotFound:
    return None
