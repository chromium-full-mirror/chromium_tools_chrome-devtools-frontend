#!/bin/sh
gsutil ls $1$(git rev-parse BISECT_HEAD)
