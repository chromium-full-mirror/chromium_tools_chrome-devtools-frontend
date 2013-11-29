#!/bin/bash
# Copyright (c) 2013 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

set -e

mark_step() {
  echo "$*"
  echo '====================='
}

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

mark_step 'Moving to the source code directory'
SOURCE_DIR=/usr/local/google/code/uploader/src
cd "$SOURCE_DIR"

mark_step 'Updating gyp'
pushd gyp
CHROMIUM_GYP_REVISION="$(curl -s http://src.chromium.org/chrome/trunk/src/DEPS | $SCRIPT_DIR/uploader_helper.py --find_project_revision='src/tools/gyp')"
svn cleanup || exit 1
svn up -r $CHROMIUM_GYP_REVISION || exit 1
popd

mark_step 'Getting the last known Blink revision'
GS_PATH=gs://chrome-devtools-frontend
KNOWN_REVISIONS_DIR="$GS_PATH/revs"
LAST_BLINK_REVISION=$(gsutil ls "$KNOWN_REVISIONS_DIR" | sed -e "s#^$KNOWN_REVISIONS_DIR/@##" | sort -nr | head -n 1)
if [ -z "$LAST_BLINK_REVISION" ]; then
    echo "Error: can not figure out the revision of the last uploaded frontend"
    exit 2
fi
echo "Last uploaded was for Blink revision $LAST_BLINK_REVISION"

mark_step 'Getting Blink revisions blacklist'
BLINK_REVISIONS_BLACKLIST_FILE=$GS_PATH/blink_revisions_blacklist
BLINK_REVISIONS_BLACKLIST=""
gsutil ls "$BLINK_REVISIONS_BLACKLIST_FILE"
if [ $? -eq 0 ]; then
    BLINK_REVISIONS_BLACKLIST=$(gsutil cat "$BLINK_REVISIONS_BLACKLIST_FILE")
fi

mark_step 'Working out the list of modified chromium branches'
BLINK_REPO_URL=svn://svn.chromium.org/blink
BRANCH_REVISION_LIST="$(svn log -qv -r $[LAST_BLINK_REVISION+1]:HEAD $BLINK_REPO_URL | $SCRIPT_DIR/uploader_helper.py --make_branch_revision_list)"

if [ -z "$BRANCH_REVISION_LIST" ]; then
    exit 100
fi

mark_step 'Building DevTools frontend for revisions'
LOCAL_STORAGE_DIR=/usr/local/google/code/uploader/storage
ZIPS_DIR="$LOCAL_STORAGE_DIR/zips"
REVS_DIR="$LOCAL_STORAGE_DIR/revs"
if [ -d $LOCAL_STORAGE_DIR ]; then
    rm -rf $LOCAL_STORAGE_DIR
fi
mkdir -p $ZIPS_DIR $REVS_DIR
for BRANCH_REVISION in $BRANCH_REVISION_LIST; do
    echo "$BRANCH_REVISION -------------"
    BRANCH_AND_REVISION=($(echo $BRANCH_REVISION | tr '@' '\n'))
    BRANCH=${BRANCH_AND_REVISION[0]}
    REVISION=${BRANCH_AND_REVISION[1]}

    echo "$BLINK_REVISIONS_BLACKLIST" | grep -w $REVISION
    if [ $? -eq 0 ]; then
        echo "Revision $REVISION is in the blacklist, skipping over"
        continue
    fi

    pushd blink
    svn cleanup || exit 3
    svn switch -r $REVISION "$BLINK_REPO_URL$BRANCH" || exit 3
    popd

    DEVTOOLS_GYP=$(find blink -type f -name devtools.gyp)
    if [ -z "$DEVTOOLS_GYP" ]; then
        echo 'Error: devtools.gyp is not found in blink'
        exit 4
    fi
    if [ -d devtools-frontend ]; then
        rm -rf devtools-frontend
    fi
    DEVTOOLS_DIR=$(dirname "$DEVTOOLS_GYP")
    GYP_GENERATORS=ninja ./gyp/gyp --toplevel-dir="$DEVTOOLS_DIR" --depth=../../../devtools-frontend --generator-output=../../../devtools-frontend "$DEVTOOLS_GYP" || exit 5
    ninja -C devtools-frontend/out/Default devtools_frontend_resources || exit 6
    ZIP_FILE_NAME=devtools_frontend.zip
    ZIP_FILE=$(pwd)/devtools-frontend/$ZIP_FILE_NAME

    pushd devtools-frontend/out/Default/resources/inspector
    # Create an AppCache manifest and patch devtools.html to point to it
    DEVTOOLS_MAIN_HTML=devtools.html
    MANIFEST_FILE_NAME=$REVISION.manifest
    MANIFEST_FILE=$MANIFEST_FILE_NAME
    cat <<EOF > $MANIFEST_FILE
CACHE MANIFEST
FALLBACK:
$DEVTOOLS_MAIN_HTML $DEVTOOLS_MAIN_HTML
CACHE:
EOF
    ls -I $MANIFEST_FILE_NAME -I Images >> $MANIFEST_FILE
    ls Images | sed -e 's/^/Images\//' >> $MANIFEST_FILE
    sed -i -e 's/^<html>/<html manifest="'$MANIFEST_FILE_NAME'">/' $DEVTOOLS_MAIN_HTML

    zip -9r $ZIP_FILE * || exit 7
    popd

    ZIP_SHA1=$(sha1sum $ZIP_FILE | awk '{print $1}')
    mv $ZIP_FILE "$ZIPS_DIR/$ZIP_SHA1.zip"
    echo "$ZIP_SHA1" > "$REVS_DIR/@$REVISION"
done

mark_step 'Uploading to Cloud Storage'
gsutil -m cp -R $LOCAL_STORAGE_DIR/* $GS_PATH || exit 8
