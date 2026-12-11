import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/models/models.dart';

/// A story (v0.68): a photo or a video (≤ 15 s) on a profile for 24 hours.
/// [url] and [posterUrl] are short-lived signed links (private storage).
@immutable
class Story {
  const Story({required this.id, required this.isVideo, required this.postedAt, this.url, this.posterUrl, this.durationMs, this.seen = false, this.views, this.status = 'LIVE', this.expiresAt});
  final String id;
  final bool isVideo;
  final String? url;
  final String? posterUrl;
  final int? durationMs;
  final DateTime postedAt;
  final DateTime? expiresAt;
  final bool seen;

  /// Only on my own stories: how many people saw it.
  final int? views;

  /// Mine only: PROCESSING · LIVE · HIDDEN (waiting for a check) · REJECTED.
  final String status;

  bool get live => status == 'LIVE';

  static Story fromJson(Map<String, dynamic> j) => Story(
        id: j['id'] as String,
        isVideo: j['kind'] == 'video',
        url: j['url'] as String?,
        posterUrl: j['posterUrl'] as String?,
        durationMs: (j['durationMs'] as num?)?.toInt(),
        postedAt: DateTime.tryParse(j['postedAt'] as String? ?? '')?.toLocal() ?? DateTime.now(),
        expiresAt: DateTime.tryParse(j['expiresAt'] as String? ?? '')?.toLocal(),
        seen: j['seen'] == true,
        views: (j['views'] as num?)?.toInt(),
        status: j['status'] as String? ?? 'LIVE',
      );
}

abstract interface class StoriesRepository {
  Future<List<Story>> mine();
  Future<List<Story>> forProfile(UserProfile p);
  Future<void> upload({required Uint8List bytes, required String mimeType});
  Future<void> delete(String id);
  Future<void> markViewed(String id);
}

class ApiStoriesRepository implements StoriesRepository {
  ApiStoriesRepository(this._api);
  final ApiClient _api;

  List<Story> _list(Map<String, dynamic>? d) => [for (final j in (d?['items'] as List? ?? const [])) Story.fromJson(Map<String, dynamic>.from(j as Map))];

  @override
  Future<List<Story>> mine() => guard(() async => _list((await _api.dio.get<Map<String, dynamic>>('/me/stories')).data));

  @override
  Future<List<Story>> forProfile(UserProfile p) => guard(() async => _list((await _api.dio.get<Map<String, dynamic>>('/profiles/${p.id}/stories')).data));

  @override
  Future<void> upload({required Uint8List bytes, required String mimeType}) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>('/me/stories/upload-url', data: {'mimeType': mimeType, 'bytes': bytes.length, 'rightsConfirmed': true});
        final id = r.data!['storyId'] as String;
        final up = Map<String, dynamic>.from(r.data!['upload'] as Map);
        // presigned POST straight to private storage: fields first, file last, no auth header
        final form = FormData.fromMap({
          ...Map<String, dynamic>.from(up['fields'] as Map),
          'file': MultipartFile.fromBytes(bytes, filename: 'story', contentType: DioMediaType.parse(mimeType)),
        });
        await Dio().post<void>(up['url'] as String, data: form);
        await _api.dio.post<void>('/me/stories/$id/complete');
      });

  @override
  Future<void> delete(String id) => guard(() => _api.dio.delete<void>('/me/stories/$id'));

  @override
  Future<void> markViewed(String id) => guard(() => _api.dio.post<void>('/stories/$id/view'));
}

/// Preview builds: a few stories made from the members' own photos; mine live on the phone.
class DemoStoriesRepository implements StoriesRepository {
  final _mine = <Story>[];
  final _seen = <String>{};
  int _n = 0;

  @override
  Future<List<Story>> mine() async => List.of(_mine);

  @override
  Future<List<Story>> forProfile(UserProfile p) async {
    // every other demo member has one or two stories
    if (p.id.hashCode.isOdd || p.photos.isEmpty) return const [];
    final now = DateTime.now();
    return [
      for (var i = 0; i < (p.photos.length > 1 ? 2 : 1); i++)
        Story(id: '${p.id}-s$i', isVideo: false, url: p.photos[i].fullUrl, posterUrl: p.photos[i].cardUrl, postedAt: now.subtract(Duration(hours: 2 + i * 3)), seen: _seen.contains('${p.id}-s$i')),
    ];
  }

  @override
  Future<void> upload({required Uint8List bytes, required String mimeType}) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    // the preview has no storage: the story shows as waiting, like one held for a check
    _mine.add(Story(id: 'mine-${_n++}', isVideo: mimeType.startsWith('video/'), postedAt: DateTime.now(), status: 'PROCESSING', views: 0));
  }

  @override
  Future<void> delete(String id) async => _mine.removeWhere((s) => s.id == id);

  @override
  Future<void> markViewed(String id) async => _seen.add(id);
}

final storiesRepositoryProvider = Provider<StoriesRepository>((ref) => useApi ? ApiStoriesRepository(ref.watch(apiClientProvider)) : DemoStoriesRepository());

final myStoriesProvider = FutureProvider.autoDispose<List<Story>>((ref) => ref.watch(storiesRepositoryProvider).mine());
final profileStoriesProvider = FutureProvider.autoDispose.family<List<Story>, UserProfile>((ref, p) => ref.watch(storiesRepositoryProvider).forProfile(p));
