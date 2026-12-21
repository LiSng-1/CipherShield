import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/vault_controller.dart';
import '../../security/ime_guard.dart';
import '../../security/password_policy.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import 'secret_field.dart';
import 'settings_sheet.dart';

String? validateDeletePassword({
  required String password,
  required String confirm,
}) {
  if (password.isEmpty) return '请输入删除密码';
  if (password.runes.length < kMinDuressPasswordLength) {
    return '删除密码至少 $kMinDuressPasswordLength 位';
  }
  if (password != confirm) return '两次输入的删除密码不一致';
  return null;
}

/// 删除密码管理弹层（真实保险箱专用）。
///
/// 设置时只把 Argon2id verifier 写入 vault.meta；**真正销毁发生在锁屏输入该密码时**：
/// 先写恢复日志 → 毁密钥材料（真实库/诱饵库/备份内嵌 meta+index）→ 立刻切空壳 decoy
/// → 后台三遍覆写并删除真实库/诱饵库/备份/日志/设置。全程不展示销毁提示/进度。
class DeletePasswordSheet extends ConsumerStatefulWidget {
  const DeletePasswordSheet({super.key});

  @override
  ConsumerState<DeletePasswordSheet> createState() =>
      _DeletePasswordSheetState();
}

class _DeletePasswordSheetState extends ConsumerState<DeletePasswordSheet> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _pw2 = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool wasEnabled}) async {
    final String? err = validateDeletePassword(
      password: _pw.text,
      confirm: _pw2.text,
    );
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(wasEnabled ? '更新删除密码？' : '启用删除密码？'),
        content: const Text(
          '在锁屏输入删除密码会立即开始全量销毁真实主账号数据：真实保险库、独立诱饵库、'
          '应用内备份、安全日志与设置；不可恢复，也无法用主密码/恢复密钥找回。\n\n'
          '销毁先毁密钥材料再后台三遍覆写。界面会进入空壳诱饵且不显示任何销毁提示。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('delete.save.confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: DsColors.danger),
            child: const Text('我明白，保存'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .setDeletePassword(_pw.text);
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(wasEnabled ? '删除密码已更新' : '删除密码已启用')),
      );
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error = ref.read(vaultControllerProvider).lastError ?? '设置失败',
      );
    }
  }

  Future<void> _clear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('关闭删除密码？'),
        content: const Text(
          '只会移除删除密码验证器，不会删除任何数据、备份或密钥。'
          '之后输入这个密码将作为普通错误密码处理。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('delete.clear.confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: DsColors.danger),
            child: const Text('确认关闭'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .clearDeletePassword();
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('删除密码已关闭')));
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error = ref.read(vaultControllerProvider).lastError ?? '关闭失败',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final VaultState vault = ref.watch(vaultControllerProvider);
    final bool enabled = vault.hasDeletePassword;
    final bool busy = vault.busy;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingSheetHeader(
              title: '删除密码',
              description: '输入即全量销毁主账号数据；界面伪装为空壳诱饵，不显示销毁提示。',
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: enabled
                      ? DsColors.danger.withValues(alpha: 0.12)
                      : DsColors.outline.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(DsRadius.pill),
                ),
                child: Text(
                  enabled ? '已启用' : '未启用',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: enabled ? DsColors.danger : DsColors.textSecondary,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.sm,
                DsSpace.lg,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(DsSpace.md),
                    decoration: BoxDecoration(
                      color: DsColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(DsRadius.md),
                      border: Border.all(
                        color: DsColors.danger.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      '高风险：输入删除密码会永久销毁真实保险库、独立诱饵库、应用内备份、'
                      '安全日志与设置；主密码与恢复密钥都无法找回。外部导出的文件不在控制范围。\n'
                      '先毁密钥材料再后台三遍覆写（随机→零→随机）；过程中界面与普通诱饵一致，'
                      '不显示进度/提示；即使被强杀，下次启动也会继续。',
                      style: TextStyle(
                        fontSize: 12,
                        color: DsColors.danger,
                        height: 1.55,
                      ),
                    ),
                  ),
                  const SizedBox(height: DsSpace.lg),
                  Text(
                    enabled
                        ? '输入新的删除密码可更新当前设置；不要与主密码、胁迫密码相同，至少 $kMinDuressPasswordLength 位。'
                        : '请设置至少 $kMinDuressPasswordLength 位、与主密码/胁迫密码不同的删除密码。'
                              '忘记后无法关闭（只能继续用主密码解锁后设置新的）。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: DsSpace.lg),
                  ImeGuard(
                    child: Column(
                      children: <Widget>[
                        SecretField(
                          key: const ValueKey('secret.delete.pw'),
                          controller: _pw,
                          hint: enabled
                              ? '新的删除密码（至少 $kMinDuressPasswordLength 位）'
                              : '删除密码（至少 $kMinDuressPasswordLength 位）',
                          onChanged: (_) => setState(() => _error = null),
                        ),
                        const SizedBox(height: DsSpace.md),
                        SecretField(
                          key: const ValueKey('secret.delete.confirm'),
                          controller: _pw2,
                          hint: '再次输入删除密码',
                          textInputAction: TextInputAction.done,
                          onChanged: (_) => setState(() => _error = null),
                          onSubmitted: (_) =>
                              busy ? null : _submit(wasEnabled: enabled),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: DsSpace.sm),
                  SizedBox(
                    height: 22,
                    child: _error == null
                        ? null
                        : Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 13,
                              color: DsColors.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                  const SizedBox(height: DsSpace.md),
                  DsButton(
                    key: const ValueKey('delete.submit'),
                    label: enabled ? '更新删除密码' : '启用删除密码',
                    icon: Icons.delete_forever_outlined,
                    loading: busy,
                    onPressed: busy ? null : () => _submit(wasEnabled: enabled),
                  ),
                  if (enabled) ...<Widget>[
                    const SizedBox(height: DsSpace.sm),
                    TextButton.icon(
                      key: const ValueKey('delete.clear'),
                      onPressed: busy ? null : _clear,
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: const Text('关闭删除密码（不会删除数据）'),
                      style: TextButton.styleFrom(
                        foregroundColor: DsColors.danger,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
