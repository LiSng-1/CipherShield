import 'package:material_ui/material_ui.dart';

import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';

class _CryptoStep {
  const _CryptoStep({
    required this.title,
    required this.badge,
    required this.icon,
    required this.summary,
    required this.chain,
    required this.points,
  });

  final String title;
  final String badge;
  final IconData icon;
  final String summary;
  final List<({String label, String sub})> chain;
  final List<String> points;
}

const List<_CryptoStep> _steps = <_CryptoStep>[
  _CryptoStep(
    title: '主密码 → 主密钥',
    badge: 'Argon2id',
    icon: Icons.password_rounded,
    summary: '主密码从不保存；每次解锁才用随机盐做内存硬 KDF。',
    chain: <({String label, String sub})>[
      (label: '主密码', sub: '不落盘 / 不上传'),
      (label: 'Argon2id + 16B 盐', sub: '标准 256MiB·t4·p2'),
      (label: '主密钥', sub: '仅内存'),
    ],
    points: <String>[
      '主密码只在你输入时存在；不写文件、不进日志、不上传。',
      'Argon2id 使用每库独立 16B 随机盐；标准档 m=256MiB / t=4 / p=2，低配档 m=32MiB / t=3 / p=1，参数记录在 vault.meta。',
      '主密钥派生后只在内存中使用；用完的缓冲区会清零（Rust zeroize/wipe）。',
      'v2 中主密钥还要与本机硬件秘密 H 经 HKDF 混合才得到槽密钥（见第 2 步）；只有主密码、没有 H 时无法解开 v2 密码槽。',
    ],
  ),
  _CryptoStep(
    title: '主密钥 → 槽密钥 → VMK',
    badge: 'HKDF v2 + 硬件绑定',
    icon: Icons.key_rounded,
    summary:
        'v2 槽密钥同时依赖 Argon2id 输出与本机 Keystore 包裹的硬件秘密 H；只复制 vault.meta 无法离线验证密码。',
    chain: <({String label, String sub})>[
      (label: '主密码', sub: '不落盘 / 不上传'),
      (label: 'Argon2id + 16B 盐', sub: '主密钥 32B'),
      (label: 'H（Keystore 包裹）', sub: 'hardware_slot'),
      (label: 'HKDF v2', sub: 'master ‖ H'),
      (label: '槽 KEK', sub: '256-bit'),
      (label: 'AES-256-GCM 解包', sub: 'password_slot'),
      (label: 'VMK', sub: '32B 随机'),
    ],
    points: <String>[
      'v2：master = Argon2id(主密码, 每库 16B 随机盐)；槽 KEK = HKDF-SHA256(salt="cbx/vault/v2", ikm=master ‖ H, info="cbx/slot-key/v2")，只用于包裹/解开 VMK。',
      'H 是 32B 随机硬件秘密，只以 Android Keystore AES-256-GCM 密文（nonce 12B + ct 48B）存于 hardware_slot；AAD 绑定 vault_id（"cbx/vault/hardware-slot/v1:" + vault_id），H 明文不落盘、不写日志。',
      'VMK 是建库时随机生成的 32B；password_slot = AES-256-GCM(槽 KEK, 12B nonce, VMK, AAD="cbx/vault/password-slot/v2:" + vault_id)。缺 H 时无法计算候选 KEK，因此不能离线验证任何密码猜测。',
      '恢复槽不依赖 H：仍用 256-bit 恢复密钥独立包裹 VMK；换机/Keystore 丢失后用恢复密钥验证并设置新主密码，重建硬件槽与密码槽（打开恢复槽属于恢复密钥本身的能力）。',
      '胁迫/删除密码仍为独立 Argon2id verifier，命中时在调用 Keystore / 打开任何槽之前由纯 Rust precheck 短路，不解出真实 VMK；H 缺失或损坏也不影响这两条逃生路径。',
      '旧 v1 库：首个密码解锁成功后自动迁移为 v2（同一 VMK、新盐、新密码槽、新 hardware_slot、新 v2- vault_id；保留恢复槽与胁迫/删除验证器）；恢复密钥重置时同样升级为 v2。',
    ],
  ),
  _CryptoStep(
    title: 'VMK → 每对象 DEK → 分段密文',
    badge: 'HKDF + AES-256-GCM',
    icon: Icons.lock_outline_rounded,
    summary: '每个文件有独立随机 DEK；即使两段明文相同，密文也不同。',
    chain: <({String label, String sub})>[
      (label: 'VMK + objSalt', sub: '每对象随机 16B'),
      (label: 'HKDF-SHA256', sub: 'cbx/obj-kek/v1'),
      (label: '对象 KEK', sub: '包裹 DEK'),
      (label: '随机 DEK', sub: '32B'),
      (label: 'AES-256-GCM', sub: '1MiB 分段'),
      (label: '.cbox 密文', sub: '含 16B tag'),
    ],
    points: <String>[
      '每个对象生成随机 objSalt 与随机 DEK(32B)；对象 KEK = HKDF-SHA256(VMK, salt=objSalt, info="cbx/obj-kek/v1")。',
      'wrapped DEK = AES-256-GCM(对象 KEK, wrapNonce, DEK, AAD=64B 对象头)；正文按 1MiB 分段，nonce=00000000||BE64(段号)。',
      '明文不整文件落盘：播放器通过本机 127.0.0.1 loopback 流式解密；文件名/大小/SHA-256/MIME/尺寸/时长放在尾部加密 manifest 中。',
      '改任意一段、调换段顺序、截断或替换对象 → GCM 认证失败，内容不会显示。',
    ],
  ),
  _CryptoStep(
    title: '索引、元数据与 Keystore',
    badge: 'CBXI + HMAC + 硬件槽',
    icon: Icons.account_tree_outlined,
    summary: '文件名/相簿/标签都在加密索引里；vault.meta 不包含任何明文密钥，v2 的硬件槽由 Keystore 密文保护。',
    chain: <({String label, String sub})>[
      (label: 'VMK', sub: '会话内'),
      (label: 'HKDF-SHA256', sub: 'cbx/index/v1'),
      (label: '索引密钥', sub: '256-bit'),
      (label: 'CBXI 密文', sub: 'index.enc'),
      (label: 'hardware_slot', sub: 'Keystore AES-GCM'),
      (label: 'Keystore HMAC', sub: 'meta_tag 防篡改'),
    ],
    points: <String>[
      'index.enc = "CBXI" || 12B nonce || AES-256-GCM(密钥, 明文索引, AAD="cbx/index/v1")；密钥 = HKDF-SHA256(VMK, info="cbx/index/v1")。',
      '缩略图与视频抽帧也以 .cbox 密文落盘。',
      'vault.meta 明文只含：schema / vault_id / 盐 / 包裹槽（v2 另含 hardware_slot）/ 恢复槽 / duress+delete verifier / fail_count；不含明文 VMK、密码或 H。',
      'meta_tag = Android Keystore HMAC-SHA256，用于发现 meta 被改/回滚；它不参与解密，不能绕过主密码。canonical 覆盖 schema、vault_id、password_slot/recovery_slot、duress、delete、fail_count 与 hardware_slot(v/nonce/ct)；旧 v1 的 canonical 保持不变。',
      '防降级：v2 的 vault_id 以 v2- 开头且 schema=2；新 Rust 拒绝 schema=1 却带 hardware_slot 或 v2- 标记的 meta，旧 App 重写/降级不会被当作 v1 解锁。',
      '边界：硬件绑定只防“离线复制 vault.meta/备份后猜密码”，不防 root/Frida/已解锁设备内存，也不消除旧 v1 备份或旧版 App 的残余链路。',
    ],
  ),
  _CryptoStep(
    title: '安全删除与销毁',
    badge: '覆写 3 遍 + 毁密钥',
    icon: Icons.delete_forever_outlined,
    summary: '先毁能解密数据的密钥材料，再用随机→零→随机覆写原数据。',
    chain: <({String label, String sub})>[
      (label: '删除密码', sub: '锁屏输入'),
      (label: '毁密钥材料', sub: 'meta/index/备份'),
      (label: '3 遍覆写', sub: '随机→零→随机'),
      (label: '不可解密', sub: '不可恢复'),
    ],
    points: <String>[
      '回收站彻底删除：密文对象/缩略图做 随机→零→随机 3 遍覆写 → truncate → delete，再移除索引。',
      '删除密码：写恢复日志 → 先毁真实库/诱饵库/应用内备份中的 vault.meta（含 v2 的 hardware_slot）、index.enc → 立刻切空壳诱饵（不显示提示/进度）→ 后台对 vault、vault_decoy、backups、security 日志、settings.json 全量 3 遍覆写并删除。Keystore 别名保留，但别名本身不能解 VMK，元数据里的硬件槽已随 meta 被毁。',
      '中断安全：日志先写；若被强杀，下次启动先幂等重做密钥材料销毁，再继续覆写；密钥已毁则剩余密文不可解。',
      '边界：Android 闪存 FTL/磨损均衡下应用层覆写是 best-effort；安全根是"密钥材料已毁 + 密文多遍覆写"。已导出到外部位置的明文文件不在应用控制范围。',
    ],
  ),
];

/// 关于 → 加密方式：交互式图文介绍。
/// 5 个可点按步骤 + 流程图 + 原理说明；所有参数与 Rust 实现一致（见 docs/14）。
class EncryptionGuidePage extends StatefulWidget {
  const EncryptionGuidePage({super.key});

  @override
  State<EncryptionGuidePage> createState() => _EncryptionGuidePageState();
}

class _EncryptionGuidePageState extends State<EncryptionGuidePage> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final _CryptoStep step = _steps[_selected];
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '加密方式',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xxxl,
        ),
        children: <Widget>[
          DsCard(
            padding: const EdgeInsets.all(DsSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF4FA3FF), DsColors.primary],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.enhanced_encryption_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: DsSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            '密盾如何加密你的数据',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '点按下面的步骤或节点，查看每一层的密钥与密文',
                            style: TextStyle(
                              fontSize: 12,
                              color: DsColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: DsSpace.md),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const <Widget>[
                    _Tag('AES-256-GCM'),
                    _Tag('Argon2id'),
                    _Tag('HKDF-SHA256'),
                    _Tag('硬件绑定'),
                    _Tag('每对象 DEK'),
                    _Tag('Keystore HMAC'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < _steps.length; i++) ...<Widget>[
                  _StepChip(
                    key: ValueKey<String>('encryption.step.$i'),
                    index: i,
                    title: _steps[i].title.split(' → ').first,
                    selected: i == _selected,
                    onTap: () => setState(() => _selected = i),
                  ),
                  if (i < _steps.length - 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: DsColors.textTertiary,
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          AnimatedSwitcher(
            duration: DsMotion.fast,
            child: Column(
              key: ValueKey<int>(_selected),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                DsCard(
                  padding: const EdgeInsets.all(DsSpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(step.icon, size: 22, color: DsColors.primary),
                          const SizedBox(width: DsSpace.sm),
                          Expanded(
                            child: Text(
                              step.title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          _Tag(step.badge),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        step.summary,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: DsSpace.lg),
                      _FlowChain(chain: step.chain),
                      const SizedBox(height: DsSpace.lg),
                      for (final String p in step.points) ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Container(
                                width: 5,
                                height: 5,
                                margin: const EdgeInsets.only(top: 6, right: 8),
                                decoration: const BoxDecoration(
                                  color: DsColors.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  p,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: DsColors.textSecondary,
                                    height: 1.55,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          DsCard(
            padding: const EdgeInsets.all(DsSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.hub_outlined,
                      size: 19,
                      color: DsColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '一句话总结',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '主密码与本机硬件绑定共同解锁一个随机主密钥（VMK）：v2 槽密钥由 Argon2id 输出与 '
                  'Keystore 包裹的硬件秘密 H 经 HKDF 混合得到；每个文件再用独立 DEK 加密。'
                  '所以改密码只需重新包裹 VMK，不必重新加密整个库；换机或本机硬件密钥失效后需用恢复密钥'
                  '重置主密码并重建绑定；删除密码/自毁则先毁掉包裹 VMK 与备份里的密钥材料，再把密文多遍覆写。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: DsColors.textSecondary,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          Text(
            '以上为密盾当前实现的算法与参数摘要；完整实现可在 Rust 核心（vault/format/stream/index）与 docs/14 查看。'
            '密码学实现不保证绝对安全，但密盾不使用自研加密算法，且不把密码/明文上传到任何服务器。',
            style: TextStyle(
              fontSize: 11.5,
              color: DsColors.textTertiary,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: DsColors.primarySoft,
        borderRadius: BorderRadius.circular(DsRadius.pill),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: DsColors.primary,
        ),
      ),
    );
  }
}

class _StepChip extends StatelessWidget {
  const _StepChip({
    super.key,
    required this.index,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: DsMotion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? DsColors.primary : DsColors.surfaceAlt,
          borderRadius: BorderRadius.circular(DsRadius.pill),
          border: Border.all(
            color: selected ? DsColors.primary : DsColors.outline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? Colors.white.withValues(alpha: 0.22)
                    : DsColors.primarySoft,
                shape: BoxShape.circle,
              ),
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : DsColors.primary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : DsColors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 横向/自动换行流程图：节点 + 箭头。小屏可横向滚动，保证不挤压。
class _FlowChain extends StatelessWidget {
  const _FlowChain({required this.chain});
  final List<({String label, String sub})> chain;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < chain.length; i++) ...<Widget>[
            Container(
              constraints: const BoxConstraints(minWidth: 74, maxWidth: 128),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: DsColors.primarySoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: DsColors.primary.withValues(alpha: 0.20),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    chain[i].label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: DsColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    chain[i].sub,
                    style: TextStyle(
                      fontSize: 10,
                      color: DsColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (i < chain.length - 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 16,
                  color: DsColors.primary,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
