import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/screens/livetv/tv_guide/widgets/channel_logo_badge.dart';
import 'package:plezy/services/livetv/live_tv_logo_cache.dart';
import 'package:plezy/widgets/app_icon.dart';

final Uint8List _kValid1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

final Uint8List _kValidSvg = Uint8List.fromList(
  utf8.encode(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 28">'
    '<rect width="40" height="28" fill="#EDEDED"/>'
    '</svg>',
  ),
);

Widget _wrap(Widget child) {
  return TranslationProvider(
    child: MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.en);
  });

  testWidgets('renders raster channel logo via Image.memory even without MultiServerProvider', (tester) async {
    final cache = LiveTvLogoCache(
      cacheDirectoryProvider: () async => null,
      httpClientFactory: () => MockClient((_) async {
        return http.Response.bytes(_kValid1x1Png, 200, headers: {'content-type': 'image/png'});
      }),
    );
    final channel = LiveTvChannel(key: 'ch-raster', callSign: 'ESPN', thumb: 'https://cdn.example.com/espn.png');

    // Pre-warm cache to verify synchronous resident rendering without flicker.
    await cache.fetch(channel);

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: channel, logoCache: cache)));
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(SvgPicture), findsNothing);
    expect(find.text('ESPN'), findsNothing);
  });

  testWidgets('renders vector SVG channel logo via SvgPicture', (tester) async {
    final cache = LiveTvLogoCache(
      cacheDirectoryProvider: () async => null,
      httpClientFactory: () => MockClient((_) async {
        return http.Response.bytes(_kValidSvg, 200, headers: {'content-type': 'image/svg+xml'});
      }),
    );
    final channel = LiveTvChannel(key: 'ch-svg', callSign: 'BBC1', thumb: 'https://cdn.example.com/bbc1.svg');

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: channel, logoCache: cache)));
    // Pump async fetch completion and rebuild.
    await tester.pump();
    await tester.pump();

    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('renders monochrome monogram/call-sign fallback when logo URL fails or is missing', (tester) async {
    final failingCache = LiveTvLogoCache(
      cacheDirectoryProvider: () async => null,
      httpClientFactory: () => MockClient((_) async => http.Response('<html>404</html>', 404)),
    );

    final brokenLogoChannel = LiveTvChannel(
      key: 'ch-fail',
      callSign: 'WNBC-DT',
      title: 'NBC 4 New York',
      thumb: 'https://cdn.example.com/broken.png',
    );

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: brokenLogoChannel, logoCache: failingCache)));
    await tester.pump();
    await tester.pump();

    expect(find.byType(Image), findsNothing);
    expect(find.byType(SvgPicture), findsNothing);
    expect(find.text('WNBC'), findsOneWidget);

    // Multi-word title without callSign derives crisp initials.
    final initialsChannel = LiveTvChannel(key: 'ch-initials', title: 'Comedy Central HD');
    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: initialsChannel, logoCache: failingCache)));
    await tester.pump();

    expect(find.text('CC'), findsOneWidget);

    // Nameless channel with no alphanumeric callSign/title falls back to live_tv_rounded icon.
    final unnamedChannel = LiveTvChannel(key: 'ch-unnamed', number: '7.1');
    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: unnamedChannel, logoCache: failingCache)));
    await tester.pump();

    final iconFinder = find.byType(AppIcon);
    expect(iconFinder, findsOneWidget);
    expect(tester.widget<AppIcon>(iconFinder).icon, Symbols.live_tv_rounded);
  });

  testWidgets('ignores stale in-flight fetch on recycled tile channel change and after dispose', (tester) async {
    final slowGate = Completer<http.Response>();
    final cache = LiveTvLogoCache(
      cacheDirectoryProvider: () async => null,
      httpClientFactory: () => MockClient((request) {
        if (request.url.path.endsWith('slow.png')) {
          return slowGate.future;
        }
        return Future<http.Response>.value(
          http.Response.bytes(_kValidSvg, 200, headers: {'content-type': 'image/svg+xml'}),
        );
      }),
    );

    final slowChannel = LiveTvChannel(key: 'ch-slow', callSign: 'SLOW', thumb: 'https://cdn.example.com/slow.png');
    final fastChannel = LiveTvChannel(key: 'ch-fast', callSign: 'FAST', thumb: 'https://cdn.example.com/fast.svg');

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: slowChannel, logoCache: cache)));
    await tester.pump();
    expect(find.text('SLOW'), findsOneWidget);

    // Recycle the same widget instance for a different channel before slowChannel finishes.
    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: fastChannel, logoCache: cache)));
    await tester.pump();
    await tester.pump();
    expect(find.byType(SvgPicture), findsOneWidget);

    // Now complete slowChannel's fetch; it must not overwrite fastChannel's SVG.
    slowGate.complete(http.Response.bytes(_kValid1x1Png, 200, headers: {'content-type': 'image/png'}));
    await tester.pump();
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    // Disposing while a fetch is still pending must not throw setState-after-dispose.
    final disposeGate = Completer<http.Response>();
    final disposeCache = LiveTvLogoCache(
      cacheDirectoryProvider: () async => null,
      httpClientFactory: () => MockClient((_) => disposeGate.future),
    );
    final pendingChannel = LiveTvChannel(key: 'ch-pend', callSign: 'PEND', thumb: 'https://cdn.example.com/pend.png');

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: pendingChannel, logoCache: disposeCache)));
    await tester.pump();
    await tester.pumpWidget(_wrap(const SizedBox.shrink()));
    disposeGate.complete(http.Response.bytes(_kValid1x1Png, 200, headers: {'content-type': 'image/png'}));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders compact 28x20 monogram without overflow', (tester) async {
    final cache = LiveTvLogoCache(cacheDirectoryProvider: () async => null);
    final channel = LiveTvChannel(key: 'ch-small', callSign: 'ESPN2-HD');

    await tester.pumpWidget(_wrap(ChannelLogoBadge(channel: channel, width: 28, height: 20, logoCache: cache)));
    await tester.pump();

    expect(find.text('ESPN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
