# Copyright (c) 2013 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

import logging
import os
import StringIO
import traceback
from zipfile import ZipFile

import file_reader

# W0232: 15,0:ContentHelper: Class has no __init__ method
# pylint: disable=W0232
class ContentHelper:
  contentExtensions = {
    '.html'    : 'text/html',
    '.jpg'     : 'image/jpeg',
    '.gif'     : 'image/gif',
    '.png'     : 'image/png',
    '.js'      : 'application/x-javascript',
    '.css'     : 'text/css',
    '.manifest': 'text/cache-manifest' }

  @staticmethod
  def contentTypeFromPath(path):
    _, extension = os.path.splitext(path)
    return ContentHelper.contentExtensions.get(extension, 'text/plain')

class ZipProxy:
  def __init__(self, config_helper, zip_file_name, path):
    self.helper = config_helper
    self.zip_file_name = zip_file_name
    self.path = path
    self.content = None
    self.content_type = None

  def read(self):
    zip_path = self.helper.get_zip_path(self.zip_file_name)
    zip_content = file_reader.read(self.helper, zip_path)
    if zip_content:
      try:
        with ZipFile(StringIO.StringIO(zip_content), 'r') as zip_obj:
          self.content = zip_obj.read(self.path)
        self.content_type = ContentHelper.contentTypeFromPath(self.path)
        return True
      except:
        logging.error(traceback.format_exc())
    return False

def read(config_helper, zip_file_name, path):
  proxy = ZipProxy(config_helper, zip_file_name, path)
  if proxy.read():
    return proxy
  return None
