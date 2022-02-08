#!/usr/bin/env python3
# Copyright (c) 2021 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

import os

MAX_CACHE_AGE = 7 * 24 * 60 * 60

# TODO(alexschulze): Files are not yet available via chrome-signed. The feature
# is tracked in https://crbug.com/1222968.
CHROME_SIGNED_BUCKET = "chrome-unsigned"
CHROME_SIGNED_ARTIFACT_PATH = "desktop-5c0tCh/%s/mac64/devtools-frontend.zip"
CHROME_SIGNED_ZIP_BASE_DIR = (
    "devtools-frontend/gen/third_party/devtools-frontend-internal/"
    "devtools-frontend/front_end/")

LEGACY_BUCKET = "chrome-devtools-frontend"

LOCAL_BUCKET = os.getenv("LOCAL_BUCKET")
IS_GAE = os.getenv("GAE_ENV") == "standard"