import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/strings.g.dart';
import '../services/livetv/apk_update_installer.dart';
import '../services/update_service.dart';
import '../widgets/dialog_action_button.dart';
import 'dialogs.dart';

Future<void> showUpdateAvailableDialog(
  BuildContext context,
  Map<String, dynamic> updateInfo, {
  required String title,
  required String dismissLabel,
  bool showSkipVersion = false,
}) {
  return showScopedDialog<void>(
    context: context,
    builder: (dialogContext) {
      return _UpdateAvailableDialog(
        updateInfo: updateInfo,
        title: title,
        dismissLabel: dismissLabel,
        showSkipVersion: showSkipVersion,
      );
    },
  );
}

class _UpdateAvailableDialog extends StatefulWidget {
  final Map<String, dynamic> updateInfo;
  final String title;
  final String dismissLabel;
  final bool showSkipVersion;

  const _UpdateAvailableDialog({
    required this.updateInfo,
    required this.title,
    required this.dismissLabel,
    required this.showSkipVersion,
  });

  @override
  State<_UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<_UpdateAvailableDialog> {
  ReleaseDownloadAsset? _androidApk;
  ReleaseDownloadAsset? _windowsZip;
  bool _isDownloading = false;
  double? _downloadProgress;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final assets = ApkUpdateInstaller.parseAssets(widget.updateInfo);
    if (Platform.isWindows) {
      _windowsZip = ApkUpdateInstaller.selectWindowsAsset(assets);
    } else if (ApkUpdateInstaller.isSupported) {
      unawaited(_resolveAndroidApk(assets));
    }
  }

  Future<void> _resolveAndroidApk(List<ReleaseDownloadAsset> assets) async {
    final abis = await ApkUpdateInstaller.getSupportedAbis();
    final match = ApkUpdateInstaller.selectAndroidApk(assets, abis);
    if (mounted && match != null) {
      setState(() => _androidApk = match);
    }
  }

  Future<void> _downloadAndInstallApk() async {
    final apk = _androidApk;
    if (apk == null || _isDownloading) return;
    setState(() {
      _isDownloading = true;
      _downloadProgress = null;
      _statusMessage = t.update.downloading;
      _errorMessage = null;
    });

    final result = await ApkUpdateInstaller.downloadAndInstall(
      asset: apk,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() {
          _downloadProgress = progress;
          _statusMessage = progress != null && progress >= 1.0 ? t.update.installing : t.update.downloading;
        });
      },
    );

    if (!mounted) return;
    switch (result) {
      case ApkInstallResult.launchedInstaller:
        Navigator.pop(context);
      case ApkInstallResult.needsUnknownSourcesPermission:
        setState(() {
          _isDownloading = false;
          _downloadProgress = null;
          _statusMessage = null;
          _errorMessage = t.update.allowUnknownSources;
        });
      case ApkInstallResult.failed:
        setState(() {
          _isDownloading = false;
          _downloadProgress = null;
          _statusMessage = null;
          _errorMessage = t.update.downloadFailed;
        });
    }
  }

  Future<void> _openUrl(String rawUrl) async {
    final url = Uri.parse(rawUrl);
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final latestVersion = widget.updateInfo['latestVersion'] as String;
    final currentVersion = widget.updateInfo['currentVersion'] as String;
    final releaseUrl = widget.updateInfo['releaseUrl'] as String;
    final canDirectInstallApk = ApkUpdateInstaller.isSupported && _androidApk != null;

    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          Text(t.update.versionAvailable(version: latestVersion), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(t.update.currentVersion(version: currentVersion), style: Theme.of(context).textTheme.bodySmall),
          if (_isDownloading) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _downloadProgress),
            const SizedBox(height: 8),
            Text(
              _downloadProgress != null
                  ? '${_statusMessage ?? t.update.downloading} ${(_downloadProgress! * 100).round()}%'
                  : (_statusMessage ?? t.update.downloading),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              _errorMessage!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        if (!_isDownloading) DialogActionButton(onPressed: () => Navigator.pop(context), label: widget.dismissLabel),
        if (!_isDownloading && widget.showSkipVersion)
          DialogActionButton(
            onPressed: () async {
              await UpdateService.skipVersion(latestVersion);
              if (context.mounted) Navigator.pop(context);
            },
            label: t.update.skipVersion,
          ),
        if (!_isDownloading && canDirectInstallApk)
          DialogActionButton(onPressed: () => unawaited(_openUrl(releaseUrl)), label: t.update.viewRelease),
        if (!_isDownloading)
          DialogActionButton(
            onPressed: canDirectInstallApk
                ? () => unawaited(_downloadAndInstallApk())
                : () => unawaited(_openUrl(_windowsZip?.downloadUrl ?? releaseUrl)),
            label: canDirectInstallApk ? t.update.downloadAndInstall : t.update.viewRelease,
            isPrimary: true,
          ),
      ],
    );
  }
}
