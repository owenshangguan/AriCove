// v0.18.0 联调测试（连着真实的 SMB 服务与 Subsonic 兼容服务跑）。
// 本文件不参与打包，仅用来验证“私有存储”新代码的真实行为。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_music_player/核心层/本地存储/设置存储.dart';
import 'package:local_music_player/数据层/取数仓库/smb仓库.dart';
import 'package:local_music_player/数据层/取数仓库/navidrome仓库.dart';

Future<List<int>> fetchBytes(String url, {int start = 0, int end = 1023}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set('Range', 'bytes=$start-$end');
    final response = await request.close();
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
    }
    return bytes;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('SMB 真实服务器：测试连接 / 列目录 / 串流桥 Range', () async {
    final config = SmbConfig(
      host: '127.0.0.1',
      share: 'AriCoveTest',
      user: 'aricovetest',
      pass: 'AriCove#2026',
    );
    SettingsStore.instance.attach('${Directory.systemTemp.path}/aricove_live.json');
    await config.save();
    final client = SmbClient(config);
    final message = await client.testConnection();
    print('SMB-TEST-CONNECT: $message');
    final root = await client.list('/');
    print('SMB-ROOT: ' + root.map((e) => e.name + (e.isDir ? '/' : '')).join(','));
    final artist = root.firstWhere((e) => e.isDir);
    final albums = await client.list(artist.path);
    final album = albums.firstWhere((e) => e.isDir);
    final files = await client.list(album.path);
    print('SMB-FILES: ' + files.map((e) => e.name).join(','));
    final songs = await client.songsOfDirectory(files);
    print('SMB-SONGS: ${songs.length}');
    expect(songs, isNotEmpty);
    final url = songs.first.playableUri.uri;
    print('SMB-URL: $url');
    final bytes = await fetchBytes(url);
    print('SMB-BRIDGE-BYTES: ${bytes.length}');
    expect(bytes.length, 1024);
    await client.close();
  });

  test('Navidrome(Subsonic) 客户端：ping / 歌手 / 专辑 / 歌曲 / 流', () async {
    const config = NavidromeConfig(
      url: 'http://127.0.0.1:4533',
      user: 'admin',
      pass: 'AriCove#2026',
    );
    final client = NavidromeClient(config);
    print('ND-PING: ${await client.testConnection()}');
    final artists = await client.rootEntries();
    print('ND-ARTISTS: ' + artists.map((e) => e.name).join(','));
    expect(artists, isNotEmpty);
    final albums = await client.children(artists.first.id);
    print('ND-ALBUMS: ' + albums.map((e) => e.name).join(','));
    expect(albums, isNotEmpty);
    final tracks = await client.children(albums.first.id);
    print('ND-TRACKS: ' + tracks.map((e) => e.name).join(','));
    final songs = client.songsOf(tracks);
    expect(songs, isNotEmpty);
    final bytes = await fetchBytes(songs.first.playableUri.uri);
    print('ND-STREAM-BYTES: ${bytes.length}');
    expect(bytes.length, 1024);
  });
}
