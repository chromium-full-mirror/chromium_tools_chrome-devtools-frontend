#!/bin/bash
# Copyright (c) 2013 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

# This enables bash to treat any unhandled non-zero exit codes as "exceptions"
set -e
source $(dirname $0)/uploader_exit_codes.sh

mark_step() {
  echo "$*"
  echo '====================='
}

unlock_git_repo() {
  local git_index_lock=".git/index.lock"
  if [ -e "$git_index_lock" ]; then
    # Can be left over from an interrupted iteration.
    # Safe to remove unless someone is trying to run two iterations in parallel.
    echo "!!! Warning: removing Git index lock in $1 repo !!!"
    rm -f "$git_index_lock"
  fi
}

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

mark_step 'Moving to the source code directory'
SOURCE_DIR=/uploader/src/chromium/src
cd "$SOURCE_DIR"

mark_step 'Updating chromium'
unlock_git_repo Chromium || exit $EXIT_CHROMIUM_UPDATE
git bisect reset || exit $EXIT_CHROMIUM_UPDATE
git reset --hard || exit $EXIT_CHROMIUM_UPDATE
git clean -df || exit $EXIT_CHROMIUM_UPDATE
git checkout -f master || exit $EXIT_CHROMIUM_UPDATE
git pull -f origin || exit $EXIT_CHROMIUM_UPDATE

mark_step 'Figuring out the list of branches'
# Special branches.
BRANCHES_LIST="master branch-heads/2454 branch-heads/2490"
# Get a list of branches that were branched after the "first good commit"
# (post-merge) on master, this is its Cr-Commit-Position:
AFTER_MERGE_COMMIT_POSITION=350370
ALL_BRANCHES=$(git branch -r --list 'branch-heads/*')
for BRANCH in $ALL_BRANCHES; do
    CR_BRANCHED_FROM=$(git log -1 --format=medium "$BRANCH" | grep "^\s*Cr-Branched-From:.*master@{\#[0-9]\+}" | tail -1)
    if [ -z "$CR_BRANCHED_FROM" ]; then
        continue
    fi
    BRANCHED_POS=$(echo "$CR_BRANCHED_FROM" | grep -Po "@{#\d+}" | grep -Po "\d+")
    if [ "$BRANCHED_POS" -ge "$AFTER_MERGE_COMMIT_POSITION" ]; then
        BRANCHES_LIST="$BRANCHES_LIST $BRANCH"
    fi
done;

mark_step 'Getting Blink revisions blacklist'
GS_PATH=gs://chrome-devtools-frontend
BLINK_REVISIONS_BLACKLIST_FILE=$GS_PATH/blink_revisions_blacklist
BLINK_REVISIONS_BLACKLIST=""
if gsutil ls "$BLINK_REVISIONS_BLACKLIST_FILE"; then
    BLINK_REVISIONS_BLACKLIST=$(gsutil cat "$BLINK_REVISIONS_BLACKLIST_FILE")
    echo $BLINK_REVISIONS_BLACKLIST > "$SCRIPT_DIR/blink_revisions_blacklist"
fi

mark_step 'Getting list of uploaded revisions (takes ~2.5m)'
KNOWN_REVISIONS_DIR="$GS_PATH/revs"
UPLOADED_REVS_FILE="$SCRIPT_DIR/uploaded_revs.txt"
gsutil ls "$KNOWN_REVISIONS_DIR" > "$UPLOADED_REVS_FILE"

mark_step 'Getting the list of commits to upload'
# The commits where LASTCHANGE.blink got fixed. All branches after the Blink merge
# should use the same as for master branch, but branches for M45 and M46 have
# their own commits.
declare -A FIRST_GOOD_COMMITS_AFTER_MERGE=(
    # A Jan 14 2019 merge commit caused some problems, so we're using a recent commit instead of the original 2015 commit: f880f0071d47ec1aa9608245222ad0b6f350e48c
    ["master"]=05e483c9aed639f11151c44ecc1d496c1fde36ee
    ["branch-heads/2454"]=2d9701ab99b7de44897c731ff8f16dafb8fd7834
    ["branch-heads/2490"]=9a2f5e019e324fab91c29681c18937c4435c309b
)
REVISION_LIST=""

# To use a hardcoded list of revisions,
# - uncomment the below `if` line and the matching 'fi'
# - Read the 'priority' comment below and add the selected revisions there.
#if [ 1 -eq 0 ]; then

for BRANCH in $BRANCHES_LIST; do
    echo "Branch $BRANCH"
    # Use bisect to find the first not yet uploaded commit.
    # First, make sure that master hasn't been uploaded and thus is "bad",
    # otherwise bisect will be confused.
    if grep -w "@$(git rev-parse $BRANCH)" "$UPLOADED_REVS_FILE"; then
        echo "On $BRANCH no new commits since the last upload"
    else
        FIRST_GOOD=${FIRST_GOOD_COMMITS_AFTER_MERGE["$BRANCH"]}
        if [ -z "$FIRST_GOOD" ]; then
            FIRST_GOOD=${FIRST_GOOD_COMMITS_AFTER_MERGE["master"]}
        fi
        git bisect start --no-checkout $BRANCH $FIRST_GOOD || exit $EXIT_LAST_UPLOADED_BLINK_REV

        # We can tell bisect to skip a bunch of revisions proactively.
        # We use the blacklist with the exception of the ~20 old non-hash revs at the top
        # And pass them all to bisect skip at once
        REVS_TO_SKIP=${BLINK_REVISIONS_BLACKLIST#*188792}
        git bisect skip $REVS_TO_SKIP

        # Disable "-e" mode since we manually handle error code below
        set +e
        git bisect run python "$SCRIPT_DIR/uploader_bisect.py" "$KNOWN_REVISIONS_DIR/@"
        bisectErrorCode=$?
        set -e
        # Error code 2 means "There are only 'skip'ped commits left to test."
        # We can safely proceed starting with BISECT_HEAD in this case.
        if [ ! $bisectErrorCode -eq 2 ] && [ ! $bisectErrorCode -eq 0 ] ; then
          exit $EXIT_LAST_UPLOADED_BLINK_REV
        fi

        # BISECT_HEAD now points to the first "bad" commit. Its parent is the last "good" commit.
        # Get the list of all "bad" commits, starting from the oldest commit.
        REVISION_LIST="$REVISION_LIST $(git rev-list --reverse $BRANCH ^BISECT_HEAD~1)"
        git bisect reset || exit $EXIT_LAST_UPLOADED_BLINK_REV
    fi
done
#fi

# Filter out all duplicates. https://iridakos.com/programming/2019/05/16/remove-duplicate-lines-preserving-order-linux
REVISION_LIST=$(echo "$REVISION_LIST" | xargs -n 1 | awk '!x[$0]++' | xargs)

mark_step 'Remove blacklist file (no longer needed)'
rm "$SCRIPT_DIR/blink_revisions_blacklist"

# Optional, add any priority revisions at the start.
# REVISION_LIST=" $REVISION_LIST"

function log_duration() {
    local start=$1
    local dur_name=$2
    local end=$(date +%s.%N)
    local process_duration=$(echo "($end - $start) * 1000" | bc | sed 's/^\./0./')
    echo "Processed $dur_name duration: $process_duration"
}

mark_step 'Building DevTools frontend for revisions and uploading to Cloud Storage'

# Keep track of revs uploaded in this iteration, for skipping
declare -A uploaded_revs

process_revision() {
    declare REVISION="$1"
    local start_time=$(date +%s.%N)

    LOCAL_STORAGE_DIR=/uploader/storage
    if [ -d $LOCAL_STORAGE_DIR ]; then
        rm -rf $LOCAL_STORAGE_DIR
    fi
    ZIPS_DIR="$LOCAL_STORAGE_DIR/zips"
    REVS_DIR="$LOCAL_STORAGE_DIR/revs"
    META_DIR="$LOCAL_STORAGE_DIR/meta"
    HASH_DIR="$LOCAL_STORAGE_DIR/hash"
    mkdir -p $ZIPS_DIR $REVS_DIR $META_DIR $HASH_DIR

    # Skip if uploaded in this iteration
    if [[ -v uploaded_revs[$REVISION] ]]; then
      echo "Skip upload. Already uploaded $REVISION in this iteration."
      log_duration "$start_time" "revision"
      continue;
    fi

    if grep -w "@$REVISION" "$UPLOADED_REVS_FILE"; then
        echo "Skip upload. Revision $REVISION was uploaded previously."
        log_duration "$start_time" "revision"
        continue
    fi

    if echo "$BLINK_REVISIONS_BLACKLIST" | grep -w $REVISION; then
        echo "Skip upload. Revision $REVISION is in the blacklist"
        log_duration "$start_time" "revision"
        continue
    fi

    echo "Processing revision: $REVISION"

    local start_checkout_time=$(date +%s.%N)
    set -x
    git reset --hard || exit $EXIT_BLINK_UPDATE
    git clean -df || exit $EXIT_BLINK_UPDATE
    git checkout -f $REVISION || exit $EXIT_BLINK_UPDATE
    set +x
    log_duration "$start_checkout_time" "checkout"

    GYP_CHROMIUM_NO_ACTION=1 gclient sync --delete_unversioned_trees --reset --with_branch_heads --force || exit $EXIT_BLINK_UPDATE

    echo "Running GN"
    if [ -d out/Default ]; then
        rm -rf out/Default
    fi
    mkdir -p out/Default
    echo "is_debug=false" > out/Default/args.gn
    gn gen out/Default || exit $EXIT_GYP_DEVTOOLS

    echo "Generating LASTCHANGE files"
    LASTCHANGE_FILE="build/util/LASTCHANGE"
    python build/util/lastchange.py > $LASTCHANGE_FILE  || exit $EXIT_GYP_DEVTOOLS

    LASTCHANGE_BLINK_FILE="build/util/LASTCHANGE.blink"
    echo "LASTCHANGE=$REVISION" > $LASTCHANGE_BLINK_FILE

    echo "Running ninja"
    ninja -C out/Default devtools_frontend_resources || exit $EXIT_BUILD_FRONTEND
    ZIP_FILE_NAME=devtools_frontend.zip
    ZIP_FILE=$(pwd)/out/$ZIP_FILE_NAME

    pushd out/Default/resources/inspector

    echo "Creating manifest"
    # Create an AppCache manifest and patch devtools.html and / or inspector.html to point to it
    MANIFEST_FILE_NAME=$REVISION.manifest
    FALLBACK_ENTRIES=
    for DEVTOOLS_MAIN_HTML in devtools.html inspector.html; do
        if [ ! -f "$DEVTOOLS_MAIN_HTML" ]; then
            continue
        fi
        sed -i -e 's/^<html>/<html manifest="'$MANIFEST_FILE_NAME'">/' $DEVTOOLS_MAIN_HTML
        FALLBACK_ENTRIES="$FALLBACK_ENTRIES $DEVTOOLS_MAIN_HTML"
    done
    if [ -z "$FALLBACK_ENTRIES" ]; then
        exit $EXIT_MANIFEST_CREATION
    fi

    cat <<EOF > $MANIFEST_FILE_NAME
CACHE MANIFEST
NETWORK:
*
FALLBACK:
EOF
    for FALLBACK_ENTRY in $FALLBACK_ENTRIES; do
        echo "$FALLBACK_ENTRY $FALLBACK_ENTRY" >> $MANIFEST_FILE_NAME
    done
    echo "CACHE:" >> $MANIFEST_FILE_NAME
    find -type f -not -name $MANIFEST_FILE_NAME -print | sed -e 's#^\./##' >> $MANIFEST_FILE_NAME

    echo "Creating a zip file"
    zip -9 --recurse-paths --quiet --display-globaldots --dot-size 1m $ZIP_FILE * || exit $EXIT_ZIP_FRONTEND

    echo "Creating meta and hash files"
    # Copy each file to hash/<sha1>, write <sha1>:<path> to meta file.
    META_FILE_NAME="$META_DIR/@$REVISION"
    for FILE_NAME in $(find -type f); do
        FILE_SHA1=$(sha1sum $FILE_NAME | awk '{print $1}')
        cp $FILE_NAME "$HASH_DIR/$FILE_SHA1"
        echo "$FILE_SHA1:${FILE_NAME##./}" >> $META_FILE_NAME
    done;

    popd

    echo "Creating revs file"
    ZIP_SHA1=$(sha1sum $ZIP_FILE | awk '{print $1}')
    mv $ZIP_FILE "$ZIPS_DIR/$ZIP_SHA1.zip"
    echo "$ZIP_SHA1" > "$REVS_DIR/@$REVISION"

    echo "Uploading to storage for revision $REVISION"
    # Comment out the line below for testing.
    gsutil -m cp -n -R $LOCAL_STORAGE_DIR/* $GS_PATH || exit $EXIT_CS_UPLOAD
    # It's been uploaded, officially
    uploaded_revs[$REVISION]=1
    log_duration "$start_time" "revision"
}

function process_rls_revisions() {
    echo "Checking for new release bot commits…"

    git fetch -f origin || exit $EXIT_CHROMIUM_UPDATE
    RLS_BOT_REVS=$(git log origin/master --all --author "\(chromium-release-autoroll\)\|\(chrome-release-bot\)" --since 1.days --format=format:%H)
    for RLS_REVISION in $RLS_BOT_REVS; do
        echo "Processing a release bot revision: $RLS_REVISION"
        process_revision $RLS_REVISION
    done

    echo "Done handling release bot commits"
}

echo "Uploading the following revisions: $(echo $REVISION_LIST)"
REVISION_LIST_ARRAY=(${REVISION_LIST})
for REVISION in $REVISION_LIST; do
    for i in "${!REVISION_LIST_ARRAY[@]}"; do
       if [[ "${REVISION_LIST_ARRAY[$i]}" = "${REVISION}" ]]; then
            # Log our progress
            echo "Processing $(expr ${i} + 1) of ${#REVISION_LIST_ARRAY[@]} total revisions";

            # Process all rls bot commits, as they are the most important.
            # Only do this every 5 revisions as `git fetch` can take a couple minutes.
            if [ $(( $(expr ${i}) % 5 )) -eq 0 ]; then
                process_rls_revisions
            fi
       fi
    done

    process_revision $REVISION
done
