import 'dart:io';
import 'dart:isolate';

import 'package:xml/xml.dart';

import 'models.dart';

const _dav = 'DAV:';
const _oc = 'http://owncloud.org/ns';
const _properties = '''
<d:prop><d:resourcetype/><d:getlastmodified/><d:getcontentlength/>
<d:getcontenttype/><oc:fileid/><oc:permissions/></d:prop>''';

const davListing = '<d:propfind xmlns:d="DAV:" xmlns:oc="$_oc">'
    '$_properties</d:propfind>';

String davSearch(String query) {
  final term = query.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  final pattern = XmlText('name:"*$term*"').toXmlString();
  return '<oc:search-files xmlns:d="DAV:" xmlns:oc="$_oc">'
      '$_properties<oc:search><oc:pattern>$pattern</oc:pattern>'
      '</oc:search></oc:search-files>';
}

String? _modified(String? value) {
  if (value == null) return null;
  try {
    return HttpDate.parse(value).toUtc().toIso8601String();
  } on HttpException {
    return null;
  }
}

List<String> _segments(Uri uri) {
  final parts = uri.pathSegments;
  return parts.isNotEmpty && parts.last.isEmpty
      ? parts.sublist(0, parts.length - 1)
      : parts;
}

// Uri.parse normalizes dot segments before callers can check the original path.
final _unsafeHref = RegExp(r'\\|(?:^|/)(?:\.|%2[eE]){1,2}(?:/|$)');

/// Keep large XML listings off the UI isolate.
Future<FbResource> readDav(String xml, Uri request, String path,
    {bool search = false}) async {
  FbResource parse() => parseDav(xml, request, path, search: search);
  return xml.length < 64 * 1024 ? parse() : await Isolate.run(parse);
}

/// Interpret hrefs as names inside the requested folder, never as request URLs.
FbResource parseDav(String xml, Uri request, String path,
    {bool search = false}) {
  final root = XmlDocument.parse(xml).rootElement;
  if (root.name.local != 'multistatus' || root.name.namespaceUri != _dav) {
    throw const FormatException('Expected a WebDAV listing.');
  }
  final prefix = _segments(request);
  final children = <FbResource>[];
  final seen = <String>{};
  var skipped = false;
  FbResource? self;
  for (final row in root.findElements('response', namespaceUri: _dav)) {
    final href = row.getElement('href', namespaceUri: _dav)?.innerText;
    final uri =
        href == null || _unsafeHref.hasMatch(href) ? null : Uri.tryParse(href);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/') ||
        (uri.hasScheme || uri.hasAuthority) &&
            (!uri.isScheme(request.scheme) ||
                !uri.hasAuthority ||
                uri.origin != request.origin)) {
      skipped = true;
      continue;
    }
    final List<String> segments;
    try {
      segments = _segments(uri);
    } on FormatException {
      skipped = true;
      continue;
    }
    final names = segments.skip(prefix.length);
    if (segments.length < prefix.length ||
        prefix.asMap().entries.any((e) => segments[e.key] != e.value) ||
        (!search && names.length > 1) ||
        !names.every(isSafeFileName)) {
      skipped = true;
      continue;
    }
    final relative = names.join('/');
    if (search && relative.isEmpty) continue;
    final props = <String, XmlElement>{};
    for (final stat in row.findElements('propstat', namespaceUri: _dav)) {
      final status = stat.getElement('status', namespaceUri: _dav)?.innerText;
      if (status == null || !status.contains(' 200 ')) continue;
      final prop = stat.getElement('prop', namespaceUri: _dav);
      if (prop == null) continue;
      for (final child in prop.childElements) {
        if (child.name.namespaceUri ==
            (child.name.local == 'permissions' || child.name.local == 'fileid'
                ? _oc
                : _dav)) {
          props[child.name.local] = child;
        }
      }
    }
    final kind = props['resourcetype'];
    if (kind == null || !seen.add(relative)) {
      skipped = true;
      continue;
    }
    final folder = kind.getElement('collection', namespaceUri: _dav) != null;
    final item = FbResource(
      path: relative.isEmpty
          ? path
          : search
              ? relative
              : '${path == "/" ? "" : path}/$relative',
      name: segments.last,
      isDir: folder,
      size: int.tryParse(props['getcontentlength']?.innerText ?? '') ?? 0,
      type: props['getcontenttype']?.innerText.split('/').first,
      modified: _modified(props['getlastmodified']?.innerText),
      davId: props['fileid']?.innerText,
      davPermissions: props['permissions']?.innerText ?? '',
    );
    if (relative.isEmpty) {
      self = item;
    } else {
      children.add(item);
    }
  }
  if (!search && self == null) {
    throw const FormatException('OpenCloud did not return the requested item.');
  }
  if (self != null && !self.isDir) return self;
  return FbResource(
    path: path,
    name: self?.name ?? '',
    size: 0,
    isDir: true,
    modified: self?.modified,
    davId: self?.davId,
    davPermissions: self?.davPermissions,
    items: children,
    hasSkippedItems: skipped,
  );
}
