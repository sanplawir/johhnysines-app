import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/johhnysines.dart';
import '../../core/services/app_update_service.dart';

/// Displays an update notification dialog with live download progress, SHA-256
/// verification, and one-click install + restart (D-pad friendly on TV).
Future<void> showAppUpdateDialog(BuildContext context, AppUpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => _AppUpdateDialog(info: info),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.info});

  final AppUpdateInfo info;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _installing = false;
  double? _progress;
  String _status = '';
  String? _error;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _startInstall() async {
    if (_installing) return;
    final token = CancelToken();
    setState(() {
      _installing = true;
      _error = null;
      _progress = 0;
      _status = 'Starting download...';
      _cancelToken = token;
    });
    try {
      await AppUpdateService.instance.downloadAndInstall(
        widget.info,
        cancelToken: token,
        onProgress: (progress, status) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _status = status;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _installing = false;
        _status = Platform.isAndroid
            ? 'Installer opened — tap Update, then Open to launch v${widget.info.latestVersion}.'
            : 'Installer launched.';
      });
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      setState(() {
        _installing = false;
        _error = 'Download failed: ${e.message ?? 'Network error'}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = widget.info;

    return PopScope(
      canPop: !_installing,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.system_update_rounded,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 10),
            const Expanded(child: Text('Update Available')),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${JohhnySines.name} v${info.latestVersion} is ready '
                '(installed: v${info.currentVersion}).',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (info.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Text(
                      info.notes,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
              if (_installing || _status.isNotEmpty) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _installing ? _progress : 1),
                const SizedBox(height: 8),
                Text(
                  _status,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_installing)
            TextButton(
              onPressed: () {
                _cancelToken?.cancel();
                Navigator.of(context).pop();
              },
              child: const Text('Cancel'),
            )
          else ...[
            if (_error != null)
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('${JohhnySines.siteUrl}#downloads'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('Open Website'),
              ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Later'),
            ),
            FilledButton.icon(
              autofocus: true,
              onPressed: _startInstall,
              icon: const Icon(Icons.download_rounded),
              label: Text(
                Platform.isWindows
                    ? 'Install & Restart'
                    : (Platform.isIOS ? 'Download Update' : 'Download & Install'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
