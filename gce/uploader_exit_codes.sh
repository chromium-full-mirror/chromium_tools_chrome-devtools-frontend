# Copyright (c) 2013 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

###############################################################################
# CAUTION
# This file is sourced by the shell and also parsed by a Python script.
# It must only contain comments, blank lines, and constant assignments with no
# whitespace around the "=" (followed by a comment describing the constant).
###############################################################################

# Exit codes for uploader_iteration.sh:
EXIT_GYP_UPDATE=50              # Updating GYP project
EXIT_LAST_UPLOADED_BLINK_REV=51 # Getting the last Blink revision from Cloud Storage
EXIT_NO_UPDATED_BRANCHES=52     # No updated branches (no changes in Blink repo)
EXIT_BLINK_UPDATE=53            # Checking out Blink branch / revision
EXIT_DEVTOOLS_GYP_FILE=54       # No devtools.gyp in Blink repo
EXIT_GYP_DEVTOOLS=55            # Running GYP for DevTools
EXIT_BUILD_FRONTEND=56          # Building DevTools Frontend
EXIT_ZIP_FRONTEND=57            # Zipping DevTools Frontend
EXIT_MANIFEST_CREATION=58       # Creating manifest file for AppCache
EXIT_CS_UPLOAD=59               # Uploading results to Cloud Storage
EXIT_CHROMIUM_UPDATE=60         # Checking out Chromium repo
