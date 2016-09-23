#!/bin/bash
# Copyright 2016 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

echo "Killing previous instance of checker.py (if applicable)"
pkill -f checker.py
nohup ./checker.py >/dev/null 2>&1 &
echo "Started checker process in background"
