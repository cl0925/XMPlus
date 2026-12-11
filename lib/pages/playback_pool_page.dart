// 会员播放池设置页：总开关 + 源地址可改可存，拉取结果就地回显。
import 'package:flutter/material.dart';

import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/playback_pool.dart';

class PlaybackPoolPage extends StatefulWidget {
  const PlaybackPoolPage({required this.runtime, super.key});

  final AppRuntime runtime;

  @override
  State<PlaybackPoolPage> createState() {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::PlaybackPoolPage.createState",
    );
    return _PlaybackPoolPageState();
  }
}

class _PlaybackPoolPageState extends State<PlaybackPoolPage> {
  late final TextEditingController _endpoint = TextEditingController(
    text: PlaybackPool.instance.endpoint,
  );
  bool _saving = false;

  PlaybackPool get _pool => PlaybackPool.instance;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState.initState",
    );
    super.initState();
    _pool.addListener(_onPoolChanged);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState.dispose",
    );
    _pool.removeListener(_onPoolChanged);
    _endpoint.dispose();
    super.dispose();
  }

  void _onPoolChanged() {
    if (mounted) setState(() {});
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _persist() async {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState._persist",
    );

    try {
      await widget.runtime.storage.transaction((state) {
        final settings = state['settings'];
        final map = settings is Map<String, dynamic>
            ? settings
            : <String, dynamic>{};
        final current = map['playbackPool'];
        final pool = current is Map<String, dynamic>
            ? current
            : <String, dynamic>{};
        pool['endpoint'] = _endpoint.text.trim();
        pool['enabled'] = _pool.enabled;
        map['playbackPool'] = pool;
        state['settings'] = map;
      });
      widget.runtime.changed();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.error,
          'settings',
          '保存会员播放池设置失败',
          error: error,
          stackTrace: stack,
        );
      }
      _notify('保存失败：$error');
    }
  }

  Future<void> _toggle(bool value) async {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState._toggle",
    );

    _pool.setEnabled(value);
    await _persist();
    if (mounted) _notify(value ? '已启用自定义播放 Cookie' : '已关闭，播放走账号默认取地址');
  }

  Future<void> _save({required bool pull}) async {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState._save",
    );

    final value = _endpoint.text.trim();
    final error = await _pool.applyEndpoint(value);
    if (error != null) {
      _notify(error);
      return;
    }
    await _persist();
    if (!pull && mounted) _notify('源地址已保存');
  }

  Future<void> _refresh() async {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState._refresh",
    );
    await _pool.refresh(force: true);
    if (mounted) _notify(_pool.status);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_pool_page.dart::_PlaybackPoolPageState.build",
    );

    final theme = Theme.of(context);
    final pool = _pool;
    final enabled = pool.enabled;
    final credential = pool.credentials;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                value: enabled,
                onChanged: _saving ? null : _toggle,
                title: const Text('使用自定义播放 Cookie'),
                subtitle: Text(
                  enabled
                      ? '取会员音频地址时用第三方 Cookie，收藏历史仍走本机账号'
                      : '已关闭：全部走本机账号的默认取地址流程',
                ),
                secondary: Icon(
                  enabled ? Icons.vpn_key : Icons.vpn_key_off_outlined,
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Cookie 源地址', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _endpoint,
                      enabled: enabled && !_saving,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'URL',
                        hintText: PlaybackPool.defaultEndpoint,
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: !enabled || _saving
                              ? null
                              : () async {
                                  setState(() => _saving = true);
                                  await _save(pull: true);
                                  if (mounted) setState(() => _saving = false);
                                },
                          icon: const Icon(Icons.cloud_download_outlined),
                          label: const Text('保存并拉取'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: !enabled || _saving
                              ? null
                              : () async {
                                  setState(() => _saving = true);
                                  await _save(pull: false);
                                  if (mounted) setState(() => _saving = false);
                                },
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('仅保存'),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: '立即拉取',
                          onPressed: !enabled || pool.loading ? null : _refresh,
                          icon: pool.loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: !enabled
              ? theme.colorScheme.surfaceContainerHighest
              : credential != null
              ? theme.colorScheme.surfaceContainerHighest
              : theme.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      !enabled
                          ? Icons.power_settings_new
                          : pool.loading
                          ? Icons.sync
                          : credential != null
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      color: !enabled
                          ? theme.colorScheme.onSurfaceVariant
                          : credential != null
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        !enabled
                            ? '已关闭，播放走账号默认取地址'
                            : pool.loading
                            ? '正在拉取…'
                            : pool.status,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (enabled && credential != null) ...[
                  const SizedBox(height: 10),
                  _line('账号 UID', credential.uid),
                  _line('设备 ID', credential.deviceId, mask: true),
                  _line('会员到期', _formatDate(pool.vipExpiry)),
                  _line('上次更新', _formatDate(pool.fetchedAt)),
                ],
                const SizedBox(height: 8),
                Text(
                  enabled
                      ? '每 30 分钟自动拉取一次；取播放地址失败时也会立即重试。'
                      : '关闭后不再拉取，也不会替换任何请求的 Cookie。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _line(String label, String value, {bool mask = false}) {
    final text = mask && value.length > 8
        ? '${value.substring(0, 4)}****${value.substring(value.length - 4)}'
        : value;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 84, child: Text(label)),
          Expanded(child: SelectableText(text)),
        ],
      ),
    );
  }

  static String _formatDate(DateTime? value) {
    if (value == null) return '未知';
    String two(int number) => number.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }
}