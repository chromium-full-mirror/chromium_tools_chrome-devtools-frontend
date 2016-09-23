#!/bin/bash
# Copyright 2016 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

sudo apt-get install -y git
cd ~/home
sudo mkdir checker
cd checker
sudo git clone https://chromium.googlesource.com/chromium/tools/chrome-devtools-frontend
sudo git clone https://chromium.googlesource.com/chromium/src --depth 500
sudo mkdir logs
cd chrome-devtools-frontend/gce && sudo ./start_checker.sh
