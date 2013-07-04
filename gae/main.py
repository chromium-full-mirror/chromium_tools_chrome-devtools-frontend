# Copyright (c) 2013 The Chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

from google.appengine.api import taskqueue
import re
# F0401:  7,0: Unable to import 'webapp2'
# pylint: disable=F0401
import webapp2

import cache
import config
import content_type
import file_reader
import zip_proxy

current_config = config.DEFAULT

class MainPage(webapp2.RequestHandler):
  def get(self):
    self.response.headers['Content-Type'] = 'text/plain'
    self.response.write(str(current_config))

class Server(webapp2.RequestHandler):
  def get(self, tag_type, tag, path):
    cache_key_name = '/res/%s/%s/%s' % (tag_type, tag, path)
    content = cache.get_content(cache_key_name)

    if not content:
      helper = config.ConfigHelper(current_config)

      if tag_type == 'rev':
        meta_file_name = helper.get_revision_path(tag)
      elif tag_type =='ver':
        meta_file_name = helper.get_version_path(tag)
      else:
        self.abort(404)

      meta_content = file_reader.read(helper, meta_file_name)
      if meta_content:
        zip_file_name = meta_content.strip(' \t\n')
      else:
        self.abort(404)

      content = zip_proxy.read(helper, zip_file_name, path)
      if not content:
        self.abort(404)
      cache.set_content(cache_key_name, content)

    self.response.headers['Content-Type'] = content_type.from_path(path)
    self.response.body = content

class LegacyStatic(Server):
  def get(self, version, path):
    # Map x.x.x.x -> x.x.x.0 to deal with patched releases
    match = re.search('(\d+\.\d+\.\d+\.)\d+', version)
    if match:
      return super(LegacyStatic, self).get('ver', match.group(1) + '0', path)
    else:
      self.abort(404)

class PreCacherFromUrl(webapp2.RequestHandler):
  def get(self):
    if config.IS_DEV_APP_SERVER:
      path = self.request.GET['path']
      url = self.request.GET['url']
      self.response.headers['Content-Type'] = 'text/plain'
      self.response.write(file_reader.precache_url(path, url))
    else:
      self.abort(403)

app = webapp2.WSGIApplication(
  [('/', MainPage),
   ('/precache_url', PreCacherFromUrl),
   webapp2.Route('/serve_<tag_type>/<tag>/<path:.*>', Server),
   webapp2.Route('/static/<version>/<path:.*>', LegacyStatic)],
  debug=config.IS_DEV_APP_SERVER)
