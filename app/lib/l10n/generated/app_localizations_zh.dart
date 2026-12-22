// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get common_ok => '确定';

  @override
  String get common_cancel => '取消';

  @override
  String get common_done => '完成';

  @override
  String get setup_language_label => '语言';

  @override
  String get settings_language_section_title => '语言';

  @override
  String get settings_language_title => '界面语言';

  @override
  String get settings_language_description => '选择应用界面语言；跟随系统时随手机系统语言自动切换';

  @override
  String get settings_language_follow_system => '跟随系统';

  @override
  String get settings_language_zh => '简体中文';

  @override
  String get settings_language_en => 'English';

  @override
  String get album_title => '相簿';

  @override
  String get album_create => '新建相簿';

  @override
  String get album_smart_section => '智能相簿';

  @override
  String get album_my_section => '我的相簿';

  @override
  String get album_longpress_hint => '长按卡片可排序 / 重命名 / 删除';

  @override
  String get album_empty_title => '还没有相簿';

  @override
  String get album_empty_message => '新建相簿后可把图片、视频加入其中；也可以先用上方智能相簿即时浏览。';

  @override
  String album_item_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '$_temp0';
  }

  @override
  String album_menu_summary(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '$name · $_temp0';
  }

  @override
  String get album_rename => '重命名';

  @override
  String get album_move_up => '上移';

  @override
  String get album_move_down => '下移';

  @override
  String get album_delete => '删除相簿';

  @override
  String get album_delete_subtitle => '只解除关联，不删除内容';

  @override
  String album_created_snack(Object name) {
    return '已创建相簿「$name」';
  }

  @override
  String album_detail_title(Object name) {
    return '相簿 › $name';
  }

  @override
  String get album_manage_tooltip => '相簿管理';

  @override
  String get album_set_cover => '设为封面';

  @override
  String album_set_cover_done(Object name) {
    return '已设为「$name」的封面';
  }

  @override
  String get album_move_to_other => '移动到其他相簿…';

  @override
  String get album_remove_from_album => '移出本相簿';

  @override
  String get album_remove_subtitle => '不删除内容';

  @override
  String album_removed_snack(Object name) {
    return '已从「$name」移出';
  }

  @override
  String get album_pick_cover_empty => '相簿里还没有条目';

  @override
  String get album_pick_cover_title => '从册内选封面';

  @override
  String get album_rename_title => '重命名相簿';

  @override
  String get album_restore_auto_cover => '恢复自动封面';

  @override
  String get album_restore_auto_cover_done => '已恢复自动封面';

  @override
  String get album_dedup_this => '对此相簿查重';

  @override
  String get album_dedup_this_subtitle => '仅检查本相簿内的条目';

  @override
  String get album_not_found_title => '相簿不存在';

  @override
  String get album_not_found_message => '该相簿可能已被删除。';

  @override
  String get album_empty_detail_title => '相簿里还没有内容';

  @override
  String get album_empty_detail_message =>
      '在图片或视频页长按条目 →「添加到相簿」，或在查看器菜单里添加到该相簿。';

  @override
  String get album_back_to_overview => '返回相簿总览';

  @override
  String album_stats_line(num count, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '$_temp0 · $size';
  }

  @override
  String get album_entry_longpress_hint => '长按条目可设为封面 / 移出';

  @override
  String get album_cover_badge => '封面';

  @override
  String album_smart_title(Object name) {
    return '智能相簿 · $name';
  }

  @override
  String get album_smart_empty_title => '没有匹配的条目';

  @override
  String get album_smart_empty_message =>
      '智能相簿按文件名/路径即时筛选（最近30天 / 截图 / 相机 / 下载），不需要也不占用索引。';

  @override
  String get album_smart_badge => '即时筛选 · 不写入索引 · 不可管理';

  @override
  String get album_name_hint => '相簿名称';

  @override
  String get album_create_action => '创建';

  @override
  String get album_add_to_title => '添加到相簿';

  @override
  String album_selected_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '已选 $_temp0';
  }

  @override
  String get album_new_name_hint => '输入新相簿名，立即建册并移入';

  @override
  String get album_create_and_move => '新建并移入';

  @override
  String album_created_moved_snack(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '已新建「$name」并移入 $_temp0';
  }

  @override
  String album_moved_into_snack(Object name) {
    return '已移入「$name」';
  }

  @override
  String album_remove_from_named(Object name) {
    return '从「$name」移除';
  }

  @override
  String get album_remove_from_named_subtitle => '只移出本相簿，不删除内容';

  @override
  String album_removed_from_named_snack(Object name) {
    return '已从「$name」移除';
  }

  @override
  String get album_move_sheet_empty => '还没有相簿，输入名称即可创建第一个相簿。';

  @override
  String get album_delete_confirm_title => '删除相簿？';

  @override
  String album_delete_confirm_message(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '将删除相簿「$name」；册内 $_temp0内容不会被删除，只解除与相簿的关联。';
  }

  @override
  String get dedup_title => '查重清理';

  @override
  String get dedup_album_title => '相簿内查重';

  @override
  String get dedup_mode_exact => '完全重复';

  @override
  String get dedup_mode_similar => '相似图片';

  @override
  String get dedup_scope_library => '全库范围';

  @override
  String dedup_scope_album(Object name) {
    return '相簿：$name';
  }

  @override
  String get dedup_strategy_exact =>
      '保留策略：完全重复组保留最早拍摄/导入时间的条目（同时间保留路径字典序第一个）。一键清除只移入回收站，可随时恢复。';

  @override
  String get dedup_strategy_similar =>
      '保留策略：相似组保留分辨率最高的条目（同分辨率保留最早时间）。一键清除只移入回收站，可随时恢复。';

  @override
  String dedup_hash_progress(Object done, Object total) {
    return '正在计算感知哈希 $done/$total…';
  }

  @override
  String get dedup_hash_hint => '大图库首次查重需为每张图片计算指纹，请稍候';

  @override
  String get dedup_empty_exact_title => '没有发现完全重复的条目';

  @override
  String get dedup_empty_similar_title => '没有发现相似的图片';

  @override
  String get dedup_empty_exact_message =>
      '按文件内容 SHA-256 分组，字节完全相同的条目才会出现在这里。目前没有需要清理的重复内容。';

  @override
  String get dedup_empty_similar_message =>
      '基于感知哈希（pHash，汉明距离 ≤ 12）聚类，相似图片会归入同一组。目前没有需要处理的相似图片。';

  @override
  String dedup_groups_found(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 组',
      zero: '0 组',
    );
    return '发现 $_temp0，已默认勾选每组除保留项外的条目';
  }

  @override
  String dedup_groups_selected(Object selected, Object total) {
    return '已选 $selected/$total 组参与一键清除';
  }

  @override
  String get dedup_select_all_groups => '全选组';

  @override
  String get dedup_clear_groups => '清空组';

  @override
  String get dedup_strategy_label_exact => '完全重复 · 保留最早时间';

  @override
  String get dedup_strategy_label_similar => '相似图片 · 保留最高分辨率';

  @override
  String get dedup_bulk_confirm_title => '一键清除重复';

  @override
  String dedup_bulk_confirm_body(
    num count,
    num days,
    Object groups,
    Object strategy,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '将移入回收站 $_temp0（来自 $groups 组），每组保留 1 项：\n$strategy\n\n条目将移入回收站，可在回收站恢复（保留 $days 天），不会被永久删除。';
  }

  @override
  String get dedup_bulk_strategy_exact =>
      '· 完全重复：保留最早拍摄/导入时间的条目，时间相同保留路径字典序第一个（字节完全相同，时间最有意义）';

  @override
  String get dedup_bulk_strategy_similar => '· 相似图片：保留分辨率最高的条目，同分辨率保留最早时间';

  @override
  String get dedup_bulk_confirm_album_only => '仅处理当前相簿范围内的条目。';

  @override
  String get trash_move_to => '移入回收站';

  @override
  String dedup_bulk_done_snack(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '已将 $_temp0移入回收站';
  }

  @override
  String get trash_view => '查看回收站';

  @override
  String get trash_moved_toast => '已移入回收站';

  @override
  String dedup_delete_done_snack(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '已移入回收站 $_temp0';
  }

  @override
  String get dedup_bulk_none => '无重复可清除';

  @override
  String dedup_bulk_button(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '一键清除重复（$_temp0）';
  }

  @override
  String dedup_delete_selected_button(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '删除所选 $_temp0';
  }

  @override
  String dedup_group_header(num count, Object group) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '第 $group 组 · $_temp0';
  }

  @override
  String dedup_group_strategy_line(num count, Object strategy) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '$strategy · 一键将移除 $_temp0';
  }

  @override
  String get dedup_keeper_badge => '保留';

  @override
  String get dedup_to_remove => '将移除';

  @override
  String get dedup_keep_this => '保留这个';

  @override
  String get trash_title => '回收站';

  @override
  String get trash_load_failed_title => '索引读取失败';

  @override
  String get trash_load_failed_fallback => '索引文件无法解密或已损坏。';

  @override
  String get trash_load_failed_hint => '已保护原始索引不被覆盖，请重新解锁重试或从备份恢复。';

  @override
  String get trash_clear => '清空';

  @override
  String get trash_empty_title => '回收站是空的';

  @override
  String get trash_empty_message =>
      '移入回收站的内容会保留一段时间，到期后下次解锁时自动彻底清理；也可以在这里手动恢复或彻底删除。';

  @override
  String trash_stats_line(num count, num days, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
      zero: '0 天',
    );
    return '$_temp0 · $size · 保留 $_temp1 · 覆写删除（3 遍）';
  }

  @override
  String get trash_purge => '彻底删除';

  @override
  String trash_purge_message(Object name) {
    return '「$name」将被永久删除：先从索引移除并落盘，再对密文对象与缩略图做 3 遍覆写（随机→零→随机）后删除，无法恢复。\n\n说明：Android 闪存磨损均衡下覆写为 best-effort，但普通数据恢复工具无法再取回完整文件。';
  }

  @override
  String get trash_purge_confirm => '永久删除';

  @override
  String get trash_biometric_purge_prompt => '确认永久删除该内容？';

  @override
  String trash_purge_partial_fail(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '已从索引移除，但安全覆写失败 $_temp0；请重试彻底删除。';
  }

  @override
  String trash_purge_failed(Object error) {
    return '彻底删除失败：$error';
  }

  @override
  String get trash_clear_confirm_title => '清空回收站';

  @override
  String trash_clear_confirm_message(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '将永久删除 $_temp0内容：先从索引移除并落盘，再对密文对象/缩略图做 3 遍覆写（随机→零→随机）后删除，无法恢复。';
  }

  @override
  String get trash_biometric_clear_prompt => '确认清空回收站？';

  @override
  String trash_clear_partial_fail(num failed, num removed) {
    String _temp0 = intl.Intl.pluralLogic(
      removed,
      locale: localeName,
      other: '$removed 项',
      zero: '0 项',
    );
    String _temp1 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: '$failed 项',
      zero: '0 项',
    );
    return '已从索引移除 $_temp0，但安全覆写失败 $_temp1；请重试彻底删除。';
  }

  @override
  String trash_clear_failed(Object error) {
    return '清空回收站失败：$error';
  }

  @override
  String trash_item_meta(num days, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
      zero: '0 天',
    );
    return '$size · 剩余 $_temp0';
  }

  @override
  String get trash_restore => '恢复';

  @override
  String get storage_title => '存储分析';

  @override
  String storage_kind_images(Object count) {
    return '图片（$count）';
  }

  @override
  String storage_kind_videos(Object count) {
    return '视频（$count）';
  }

  @override
  String storage_kind_files(Object count) {
    return '文件（$count）';
  }

  @override
  String storage_active_total(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '活动内容明文合计（$_temp0）';
  }

  @override
  String storage_trash_row(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
      zero: '0 项',
    );
    return '回收站（$_temp0）';
  }

  @override
  String storage_album_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个',
      zero: '0 个',
    );
    return '$_temp0';
  }

  @override
  String get storage_thumb_cache => '缩略图内存缓存（LRU）';

  @override
  String get storage_vault_disk => 'vault 目录实际占盘（密文+meta）';

  @override
  String get storage_calculating => '计算中…';

  @override
  String get storage_note => '「明文合计」按解密后大小统计；实际写入磁盘的是 CBOX 密文对象与加密缩略图。';

  @override
  String get storage_refresh => '刷新';

  @override
  String get disguise_title => '伪装壳';

  @override
  String get disguise_intro =>
      '选择桌面图标与名称。所有图标都已内置在本机，不联网；点击任意应用可先预览，确认后才会切换。切换期间原入口隐藏，数据与保险箱不受影响。';

  @override
  String get disguise_current_label => '当前使用';

  @override
  String get disguise_loading => '读取中…';

  @override
  String get disguise_preview => '预览';

  @override
  String get disguise_search_hint => '搜索应用名称或包名';

  @override
  String get disguise_search_clear => '清空搜索';

  @override
  String get disguise_default_subtitle => '默认入口 · 密盾';

  @override
  String get disguise_builtin_subtitle => '内置形象';

  @override
  String get disguise_current_fallback => '当前伪装入口';

  @override
  String disguise_switched_snack(Object name) {
    return '桌面图标已切换为「$name」，桌面入口可能稍后刷新';
  }

  @override
  String get disguise_switch_failed => '切换失败（仅 Android 支持）';

  @override
  String get disguise_section_builtin => '默认与内置入口';

  @override
  String disguise_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个',
      zero: '0 个',
    );
    return '$_temp0';
  }

  @override
  String get disguise_section_apps => '内置形象';

  @override
  String get disguise_section_results => '搜索结果';

  @override
  String disguise_search_empty(Object query) {
    return '没有匹配「$query」的应用';
  }

  @override
  String get disguise_search_empty_hint => '试试形象名称或包名的一部分，例如「晨光」或 app001';

  @override
  String get disguise_preview_title => '伪装壳预览';

  @override
  String get disguise_in_use => '使用中';

  @override
  String get disguise_confirm_note =>
      '确认后桌面图标与名称会变为上方预览，原桌面入口将隐藏。当前打开的页面、数据和保险箱不受影响。';

  @override
  String get disguise_confirm_current => '当前使用中';

  @override
  String get disguise_confirm_use => '使用此图标与名称';

  @override
  String get data_err_bad_password => '密码错误';

  @override
  String get data_err_fail_locked => '尝试次数过多，账户已锁定，请用恢复密钥重置。数据未被删除。';

  @override
  String get data_err_meta => '保险箱元数据异常或版本不受支持，请用恢复密钥恢复。';

  @override
  String get data_err_hardware_missing =>
      '本机硬件密钥不存在或已失效，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。';

  @override
  String get data_err_hardware_missing_recovery =>
      '本机硬件密钥不存在或已失效，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。当前可先用恢复密钥进入并导出数据。';

  @override
  String get data_err_hardware_invalid =>
      '本机硬件密钥与保险箱不匹配，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机。';

  @override
  String get data_err_hardware_invalid_recovery =>
      '本机硬件密钥与保险箱不匹配，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机。当前可先用恢复密钥进入并导出数据。';

  @override
  String get data_err_hardware_unavailable =>
      '本机硬件密钥服务暂时不可用，请稍后重试；若持续失败，请用恢复密钥重置主密码。';

  @override
  String get data_err_hardware_unavailable_recovery =>
      '本机硬件密钥服务暂时不可用，请稍后重试；若持续失败，请用恢复密钥重置主密码。当前可先用恢复密钥进入并导出数据。';

  @override
  String get data_err_create_hardware =>
      '无法创建本机硬件密钥（Keystore 不可用），未创建保险箱；请重启设备后重试。';

  @override
  String get data_create_vault_failed => '创建保险箱失败，未写入任何数据；请重试。';

  @override
  String data_unlock_failed_code(Object code) {
    return '解锁失败（$code），请用恢复密钥恢复。';
  }

  @override
  String get data_duress_not_unlocked => '仅解锁状态可设置胁迫密码';

  @override
  String data_duress_min_length(Object length) {
    return '胁迫密码至少 $length 位';
  }

  @override
  String get data_duress_conflict => '胁迫密码不能与主密码或删除密码相同';

  @override
  String data_set_failed_code(Object code) {
    return '设置失败（$code）';
  }

  @override
  String get data_set_failed => '设置失败';

  @override
  String get data_delete_not_unlocked => '仅解锁状态可设置删除密码';

  @override
  String data_delete_min_length(Object length) {
    return '删除密码至少 $length 位';
  }

  @override
  String get data_delete_conflict => '删除密码不能与主密码或胁迫密码相同';

  @override
  String get data_delete_clear_not_unlocked => '仅解锁状态可清除删除密码';

  @override
  String data_close_failed_code(Object code) {
    return '关闭失败（$code）';
  }

  @override
  String get data_close_failed => '关闭失败';

  @override
  String get data_duress_clear_not_unlocked => '仅解锁状态可清除胁迫密码';

  @override
  String get data_recovery_key_invalid => '恢复密钥无效';

  @override
  String data_recovery_failed_code(Object code) {
    return '恢复失败（$code）';
  }

  @override
  String data_recovery_failed_meta(Object code) {
    return '恢复失败（$code），请确认备份/元数据未损坏。';
  }

  @override
  String get data_recovery_failed_retry => '恢复失败，请重试。';

  @override
  String get data_reset_password_conflict => '新主密码不能与胁迫密码或删除密码相同';

  @override
  String data_reset_failed_code(Object code) {
    return '重置失败（$code），原数据未变，请重试。';
  }

  @override
  String get data_reset_failed_write_meta => '重置失败：无法写入保险箱元数据，原数据未变，请重试。';

  @override
  String get data_change_password_not_unlocked => '仅解锁状态可修改主密码';

  @override
  String get data_new_password_same_as_old => '新密码与原密码相同（拒绝，换一个新密码）';

  @override
  String get data_old_password_wrong => '原密码错误';

  @override
  String data_change_failed_code(Object code) {
    return '修改失败（$code）';
  }

  @override
  String get data_change_failed => '修改失败';

  @override
  String get data_export_not_unlocked => '仅解锁状态可导出备份';

  @override
  String get data_enter_master_password => '请输入主密码';

  @override
  String get data_integrity_warning => '保险箱元数据完整性校验异常：文件可能被修改，已记录安全日志';

  @override
  String get data_enter_old_password => '请输入原密码';

  @override
  String get data_enter_new_password => '请输入新密码';

  @override
  String get data_password_mismatch => '两次输入的新密码不一致';

  @override
  String get data_kdf_tier_standard => '标准档';

  @override
  String get data_kdf_tier_low => '低配档';

  @override
  String data_index_load_failed(Object detail) {
    return '索引读取失败：$detail';
  }

  @override
  String get data_index_write_locked => '保险库未解锁：拒绝写入索引';

  @override
  String get data_index_write_not_loaded => '索引尚未加载完成：拒绝写入索引';

  @override
  String get data_album_unnamed => '未命名相簿';

  @override
  String get data_tamper_state_invalid =>
      '防篡改状态校验失败（可能被修改、损坏或密钥丢失）：环境提示计数已暂停，密码解锁不受影响；请在设置中重置防篡改保护';

  @override
  String get data_tamper_state_unavailable =>
      '防篡改状态暂时无法校验（系统密钥服务不可用）：环境提示计数已暂停，密码解锁不受影响；请稍后重启或重置防篡改保护';

  @override
  String data_tamper_env_warn_persist_failed(Object signature) {
    return '环境提示（$signature）：检测到可疑环境特征（如 root/调试/模拟器），结果仅供参考，不保证 100% 准确；本次未能写入提示状态，不影响密码解锁与数据';
  }

  @override
  String data_tamper_env_warn_repeat(Object signature) {
    return '环境提示（$signature）：多次冷启动（2 次及以上）检测到同类环境特征；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据';
  }

  @override
  String data_tamper_env_warn(Object signature) {
    return '环境提示（$signature）：检测到可疑环境特征（如 root/调试/模拟器）；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据';
  }

  @override
  String get data_tamper_clear_persist_failed =>
      '环境提示状态更新失败：本次未能清除提示计数；不影响密码解锁或保险库数据；如重启后仍出现，请在设置中重置防篡改保护';

  @override
  String get data_import_phase_preparing => '正在准备导入';

  @override
  String get data_import_phase_reading => '正在加密导入';

  @override
  String get data_import_phase_thumbnails => '正在生成缩略图';

  @override
  String get data_import_phase_indexing => '正在写入保险箱索引';

  @override
  String get data_import_manifest_empty =>
      'manifest.sha256 为空或无法解析：已隔离全部文件，未导入任何内容';

  @override
  String data_import_manifest_failed(Object error) {
    return 'manifest.sha256 读取或解析失败（$error）：已隔离全部文件，未导入任何内容';
  }

  @override
  String data_export_exif_too_large(Object mb) {
    return '图片过大（超过 $mb MB），无法在内存中安全剥离 EXIF。请关闭设置「导出时剥离 EXIF」后重试。';
  }

  @override
  String get data_export_exif_processing => '正在处理图片并剥离 EXIF…';

  @override
  String get data_export_exif_undecodable =>
      '该 JPEG 图片无法解码，已取消导出（关闭「导出时剥离 EXIF」后可原样导出）。';

  @override
  String get data_export_exif_writing => '已剥离 EXIF，正在写入…';

  @override
  String get data_export_exif_non_jpeg_warning =>
      '仅 JPEG 图片支持自动剥离 EXIF；当前图片按原格式导出。';

  @override
  String data_backup_export_interrupted(Object error) {
    return '导出失败：写入目标中断（未完成文件已清理）：$error';
  }

  @override
  String get data_backup_export_file_missing => '导出失败：备份文件不存在（可能已被删除）';

  @override
  String data_backup_export_picker_failed(Object error) {
    return '导出失败：无法打开系统保存位置选择器：$error';
  }

  @override
  String data_backup_export_open_failed(Object error) {
    return '导出失败：无法打开导出目标：$error';
  }

  @override
  String get data_export_partial_empty => '没有选中任何条目';

  @override
  String data_export_partial_object_missing(Object fileName) {
    return '对象缺失，已取消导出：$fileName';
  }

  @override
  String data_export_partial_verify_failed(Object fileName) {
    return '源对象校验不符，已取消导出：$fileName';
  }

  @override
  String data_export_partial_failed(Object error) {
    return '导出失败：$error';
  }

  @override
  String get data_smart_album_recent30 => '最近30天';

  @override
  String get data_smart_album_screenshots => '截图';

  @override
  String get data_smart_album_camera => '相机';

  @override
  String get data_smart_album_downloads => '下载';

  @override
  String get data_capsule_all => '全部';

  @override
  String get data_capsule_favorite => '收藏';

  @override
  String get data_capsule_unfavorite => '未收藏';

  @override
  String get data_capsule_inbox => '收件箱';

  @override
  String get data_capsule_unsorted => '未整理';

  @override
  String get data_capsule_large => '大文件';

  @override
  String get data_capsule_recent_import => '最近添加';

  @override
  String get data_capsule_last_month => '上个月';

  @override
  String get data_capsule_summary_all => '显示全部条目';

  @override
  String get data_capsule_summary_favorite => '仅收藏的条目';

  @override
  String get data_capsule_summary_unfavorite => '未收藏的条目';

  @override
  String get data_capsule_summary_inbox => '收件箱中的条目';

  @override
  String get data_capsule_summary_unsorted => '未进收件箱且未归入相簿';

  @override
  String get data_capsule_summary_large => '大于等于设置里的大文件阈值';

  @override
  String get data_capsule_summary_recent_import => '7 天内导入的条目';

  @override
  String get data_capsule_summary_last_month => '拍摄于上个自然月';

  @override
  String get data_capsule_summary_screenshots => '文件名/路径含截图关键词（同智能相簿）';

  @override
  String get data_capsule_summary_camera => '文件名/路径含相机关键词（同智能相簿）';

  @override
  String get data_capsule_summary_downloads => '文件名/路径含下载关键词（同智能相簿）';

  @override
  String get data_capsule_summary_no_predicate => '等同全部（无谓词）';

  @override
  String data_capsule_summary_keyword(Object keyword) {
    return '含「$keyword」';
  }

  @override
  String data_capsule_summary_days(num days) {
    return '近 $days 天拍摄';
  }

  @override
  String get data_capsule_summary_empty => '无条件（等同全部）';

  @override
  String get data_editor_filter_original => '原图';

  @override
  String get data_editor_filter_mono => '黑白';

  @override
  String get data_editor_filter_warm => '暖阳';

  @override
  String get data_editor_filter_cool => '冷调';

  @override
  String get data_editor_filter_film => '胶片';

  @override
  String get data_editor_filter_vivid => '鲜明';

  @override
  String data_editor_image_too_large(
    Object action,
    Object height,
    Object limit,
    Object mp,
    Object width,
  ) {
    return '图片过大（$width×$height，约 $mp MP），超过编辑器$action上限 $limit MP，请先缩小图片后再编辑';
  }

  @override
  String get data_editor_decode_failed => '无法解码这张图片';

  @override
  String get data_editor_action_save => '保存';

  @override
  String get data_editor_action_preview => '预览';

  @override
  String get home_tab_image => '图片';

  @override
  String get home_tab_video => '视频';

  @override
  String get home_tab_file => '文件';

  @override
  String get home_tab_settings => '设置';

  @override
  String get home_sort_title => '排序';

  @override
  String get home_header_album => '相簿';

  @override
  String get home_header_select => '选择';

  @override
  String get home_search_images_hint => '搜索图片文件名或备注';

  @override
  String get home_search_videos_hint => '搜索视频文件名或备注';

  @override
  String get home_search_files_hint => '搜索文件名或备注';

  @override
  String get home_search_clear => '清空搜索';

  @override
  String get home_search_no_match_title => '没有匹配的文件';

  @override
  String home_search_no_match_message(Object query) {
    return '没有文件名或备注包含「$query」的文件。';
  }

  @override
  String home_count_size(num count, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
    );
    return '$_temp0 · $size';
  }

  @override
  String home_count_items(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 项',
    );
    return '$_temp0';
  }

  @override
  String get home_sort_field_label => '字段';

  @override
  String get home_sort_direction_label => '方向';

  @override
  String get home_sort_field_date => '日期';

  @override
  String get home_sort_field_name => '名称';

  @override
  String get home_sort_field_size => '大小';

  @override
  String get home_sort_field_type => '类型';

  @override
  String get home_sort_desc => '降序';

  @override
  String get home_sort_asc => '升序';

  @override
  String get home_sort_viewer_hint => '查看器翻页顺序与网格当前排序/筛选结果一致。';

  @override
  String get home_import_title => '导入';

  @override
  String get home_import_guide =>
      '推荐直接从系统相册/文件多选导入，App 会边读边加密写入保险箱（全程零存储权限）。也可把明文文件放入下方导入目录（可用数据线 / 文件管理拷贝）后扫描导入；若目录内有 manifest.sha256 将逐文件校验，不符的进入隔离区。';

  @override
  String get home_import_pick_media => '选择照片/视频（推荐）';

  @override
  String get home_import_pick_files => '选择文件（可多选）';

  @override
  String get home_import_pick_saf => '选择系统文件夹（SAF）';

  @override
  String get home_import_scan_dir => '扫描导入目录';

  @override
  String get home_import_action => '导入数据';

  @override
  String get home_import_in_progress => '导入中…';

  @override
  String get home_import_files_action => '导入文件';

  @override
  String get home_empty_images_title => '还没有图片';

  @override
  String get home_empty_images_message =>
      '从解密后的明文文件夹导入，或把文件放进导入目录后扫码导入。\n导入后以 CBOX 加密对象保存，并自动生成时间轴与相簿。';

  @override
  String get home_empty_videos_title => '还没有视频';

  @override
  String get home_empty_videos_message => '导入的视频同样全程流式解密播放，不会产生明文文件。';

  @override
  String get home_empty_files_title => '还没有文件';

  @override
  String get home_empty_files_message =>
      '非图片/视频的文档会归类到这里；点击「导入文件」多选导入，或到「图片」页用照片/文件夹批量导入。';

  @override
  String get home_action_multi_select => '多选';

  @override
  String get home_action_multi_select_hint => '选中此条目并进入多选；长按拖动可连续刷选';

  @override
  String get home_action_favorite => '收藏';

  @override
  String get home_action_unfavorite => '取消收藏';

  @override
  String get home_action_clear_inbox => '清除收件箱标记';

  @override
  String get home_action_add_to_album => '添加到相簿…';

  @override
  String get home_action_move_to_trash => '移入回收站';

  @override
  String home_snack_soon(Object what) {
    return '$what（后续里程碑接入）';
  }

  @override
  String get home_snack_locked => '保险箱未解锁';

  @override
  String get home_snack_index_blocked => '索引读取失败，已禁止写入；请重新解锁或从备份恢复';

  @override
  String home_batch_failed(Object error) {
    return '操作失败：$error';
  }

  @override
  String home_batch_favorited(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已收藏 $count 项',
    );
    return '$_temp0';
  }

  @override
  String home_batch_unfavorited(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已取消收藏 $count 项',
    );
    return '$_temp0';
  }

  @override
  String home_batch_recycled(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已移入回收站 $count 项',
    );
    return '$_temp0';
  }

  @override
  String get home_undo => '撤销';

  @override
  String home_import_failed(Object error) {
    return '导入失败：$error';
  }

  @override
  String get home_saf_android_only => 'SAF 文件夹选择仅在 Android 设备可用';

  @override
  String get home_photo_picker_android_only => '照片选择器仅在 Android 设备可用';

  @override
  String get home_file_picker_android_only => '文件选择器仅在 Android 设备可用';

  @override
  String home_import_source_scan(Object path) {
    return '扫描导入目录 · $path';
  }

  @override
  String home_import_source_saf(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个文件',
    );
    return 'SAF 文件夹（$_temp0）';
  }

  @override
  String home_import_source_photos(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个文件',
    );
    return '照片/视频选择器（$_temp0）';
  }

  @override
  String home_import_source_files(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个文件',
    );
    return '文件选择器（$_temp0）';
  }

  @override
  String get home_import_source_files_plain => '文件选择器';

  @override
  String get home_index_error_title => '保险箱索引读取失败';

  @override
  String get home_index_error_message => '索引文件无法解密或已损坏。';

  @override
  String get home_index_error_hint =>
      '已保护原始索引不被覆盖：当前禁止导入、删除等写入操作。请重新解锁重试，或从备份恢复。';

  @override
  String get home_timeline_today => '今天';

  @override
  String get home_timeline_yesterday => '昨天';

  @override
  String home_timeline_year(Object year) {
    return '$year年';
  }

  @override
  String get home_vault_title => '本地保险箱';

  @override
  String get home_vault_desc => 'AES-256-GCM · Argon2id · 仅本机回环';

  @override
  String get home_vault_local_badge => '本地';

  @override
  String get home_settings_section_title => '设置分类';

  @override
  String home_settings_appearance_subtitle(Object columns, Object theme) {
    return '主题 $theme · 网格 $columns 列 · 触感与动效';
  }

  @override
  String home_settings_security_subtitle(Object seconds) {
    return '自动锁定 $seconds 秒 · 截屏保护 · 主密码与进阶安全';
  }

  @override
  String get home_settings_playback_subtitle => '倍速 · 画中画 · 手势与查看器';

  @override
  String get home_settings_data_subtitle => '导入 · 整库备份 · 回收站与查重';

  @override
  String get home_settings_permissions_subtitle => '查看权限状态 · 主动开启通知/旧版存储权限';

  @override
  String home_settings_about_subtitle(Object version) {
    return '版本 $version';
  }

  @override
  String get home_settings_decoy_section_session => '会话';

  @override
  String get home_settings_decoy_appearance_subtitle =>
      '主题 · 深色时间表 · 网格与缩略图 · 触感与动效';

  @override
  String get home_settings_decoy_security_subtitle =>
      '自动锁定 · 截屏保护 · 模糊预览 · 接近感应';

  @override
  String get home_settings_decoy_playback_subtitle => '倍速 · 画中画 · 手势 · 查看器布局';

  @override
  String get home_settings_decoy_data_subtitle => '导入 · 存储分析 · 回收站与查重';

  @override
  String get home_settings_decoy_lock_now_subtitle => '关闭当前页面并回到锁屏';

  @override
  String get home_import_result_title => '导入结果';

  @override
  String home_import_result_source(Object source) {
    return '来源：$source';
  }

  @override
  String home_import_result_summary(
    Object failed,
    Object imported,
    Object quarantined,
  ) {
    return '成功 $imported，隔离 $quarantined，失败 $failed';
  }

  @override
  String home_import_result_quarantined(Object files) {
    return '隔离（manifest 校验不符）：$files';
  }

  @override
  String home_import_result_failed(Object errors) {
    return '失败：$errors';
  }

  @override
  String get home_import_result_ok => '好的';

  @override
  String get home_delete_request_permission => '申请旧版存储读写权限…';

  @override
  String get home_delete_waiting_consent => '等待系统确认删除原文件…';

  @override
  String get home_delete_title => '导入完成';

  @override
  String home_delete_ask(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个原文件',
    );
    return '是否删除设备上的 $_temp0？\n删除后保险箱以外的副本将无法恢复。';
  }

  @override
  String get home_delete_keep => '保留原文件';

  @override
  String home_delete_remove(Object count) {
    return '删除原文件（$count）';
  }

  @override
  String get home_delete_consent_note =>
      '删除相册媒体 / 下载等文件时，系统会弹出删除确认框，请选择允许；Android 10 及以下会先申请旧版存储权限。只读的云盘/文档来源可能无法删除。';

  @override
  String get home_delete_in_progress => '正在删除原文件';

  @override
  String home_delete_progress(Object done, Object total) {
    return '$done / $total';
  }

  @override
  String home_delete_done_all(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已删除 $count 个原文件',
    );
    return '$_temp0';
  }

  @override
  String get home_delete_result_title => '原文件清理结果';

  @override
  String home_delete_summary_ok(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个原文件',
    );
    return '共 $_temp0已清理，保险箱中的加密数据不受影响。';
  }

  @override
  String home_delete_summary_partial(Object deleted, Object failed) {
    return '已删除 $deleted 个，未能删除 $failed 个。';
  }

  @override
  String home_delete_failed_list(Object files) {
    return '未删除：$files';
  }

  @override
  String get home_delete_failed_more => '等';

  @override
  String get home_delete_hint_legacy_denied =>
      '未获得旧版存储权限；原文件已保留，可到「设置 → 权限管理」开启后重试，或在系统相册 / 文件管理中手动删除。';

  @override
  String get home_delete_hint_consent_cancelled =>
      '你已在系统删除确认中选择保留，原文件未删除；可稍后重试或在系统相册 / 文件管理中手动删除。';

  @override
  String get home_delete_hint_consent_not_started =>
      '系统删除确认未能发起（来源或系统不支持），已尝试直接删除；仍未删除的请在系统相册 / 文件管理中手动删除。';

  @override
  String get home_delete_hint_consent_both =>
      '你已在系统删除确认中选择保留（原文件已保留）；另有来源的系统删除确认未能发起，请在系统相册 / 文件管理中手动删除。';

  @override
  String get home_delete_hint_generic =>
      '未能删除的文件可能没有写入授权，或来源仅支持只读；请在系统相册 / 文件管理中手动删除。';

  @override
  String home_import_progress_count(Object done, Object total) {
    return '已完成 $done / $total 个文件';
  }

  @override
  String get home_import_reading_list => '正在读取文件列表…';

  @override
  String get home_import_keep_foreground => '文件会逐个加密入库，请保持应用在前台；写入完成后会自动显示结果。';

  @override
  String home_import_progress_a11y_status(
    Object done,
    Object title,
    Object total,
  ) {
    return '$title，已完成 $done / $total 个文件';
  }

  @override
  String home_import_progress_a11y_current(Object name) {
    return '，当前 $name';
  }

  @override
  String get security_section_title => '安全（进阶）';

  @override
  String get security_instant_lock_title => '切后台立即锁定';

  @override
  String get security_instant_lock_subtitle => '关闭则按自动锁定秒数在后台计时';

  @override
  String get security_unlock_delay_title => '解锁失败延迟';

  @override
  String get security_unlock_delay_subtitle => '按连续失败次数累加，封顶 60 秒；可自定义毫秒值';

  @override
  String get security_unlock_delay_sheet_description =>
      '每次密码错误后的等待时间 = 基础延迟 × 连续失败次数，最高 60 秒。这是体验层限速，真正的离线猜解成本由 Argon2id 提供。';

  @override
  String get security_unlock_delay_off => '关闭';

  @override
  String security_unlock_delay_ms(Object ms) {
    return '$ms ms';
  }

  @override
  String security_unlock_delay_seconds(Object seconds) {
    return '$seconds 秒';
  }

  @override
  String get security_unlock_delay_preset_off_subtitle =>
      '不额外等待（Argon2id 计算仍需要时间）';

  @override
  String get security_custom_delay_title => '自定义基础延迟（毫秒）';

  @override
  String security_custom_delay_hint(Object max) {
    return '输入 0–$max 的整数；0 表示关闭。';
  }

  @override
  String security_custom_delay_error(Object max) {
    return '请输入 0–$max 的整数（毫秒）';
  }

  @override
  String get security_custom_delay_hint_example => '例如 750';

  @override
  String get security_custom_delay_save => '保存自定义延迟';

  @override
  String get security_fail_policy_title => '连续失败处置';

  @override
  String get security_fail_policy_description =>
      '连续输错达到阈值后的处置方式（三选一）：\n· 锁定（推荐）——锁定账户、数据不销毁；主密码不再接受，用恢复密钥可立即重置解锁。防止他人拿手机故意输错密码销毁你的数据（DoS）。\n· 锁定并销毁——锁定之外同时 crypto-shred 整库（不可恢复）；即旧版“连续失败自毁”行为，仅在“数据绝不能落入他人之手”高于一切时选择。\n· 仅延迟累加——不锁不毁，只按失败次数加大解锁等待，纯减慢猜解。\n推荐「锁定」：防恶意销毁（DoS）优先，防爆破由硬件绑定 + 指数延迟兜底。';

  @override
  String get security_fail_policy_lock_label => '锁定';

  @override
  String get security_fail_policy_lock_subtitle => '推荐 · 达到阈值后锁定账户，数据不受损失';

  @override
  String get security_fail_policy_lock_destroy_label => '锁定并销毁';

  @override
  String get security_fail_policy_lock_destroy_subtitle =>
      '旧版“连续失败自毁” · crypto-shred 整库，不可恢复';

  @override
  String get security_fail_policy_delay_label => '仅延迟累加';

  @override
  String get security_fail_policy_delay_subtitle => '不锁不毁 · 只按失败次数加大等待';

  @override
  String get security_fail_policy_lock_summary =>
      '推荐 · 达到阈值后锁定账户、数据不销毁；恢复密钥可立即重置解锁';

  @override
  String get security_fail_policy_lock_destroy_summary =>
      '达到阈值后锁定并 crypto-shred 整库（不可恢复）· 旧版“连续失败自毁”行为';

  @override
  String get security_fail_policy_delay_summary => '不锁不毁，仅按失败次数累加解锁延迟，纯减慢猜解';

  @override
  String get security_fail_threshold_title => '处置阈值';

  @override
  String security_fail_threshold_count(Object count) {
    return '$count 次失败';
  }

  @override
  String get security_fail_threshold_legacy_subtitle => '旧版设置保留';

  @override
  String get security_fail_threshold_default_subtitle => '默认 · 推荐';

  @override
  String get security_fail_threshold_lenient_subtitle => '更宽容';

  @override
  String get security_fail_threshold_description =>
      '连续输错达到该次数后执行「连续失败处置」（锁定或锁定并销毁）；阈值越小越安全、误触风险越高，请谨慎设置';

  @override
  String get security_proximity_title => '接近感应防护';

  @override
  String get security_proximity_subtitle => '贴近/遮挡时遮罩并暂停播放（解锁后生效）';

  @override
  String get security_ime_switch_title => '自动切换系统输入法';

  @override
  String get security_ime_switch_subtitle => '密码框聚焦时尝试自动切到系统输入法；部分机型受限，不会阻断输入';

  @override
  String get security_duress_title => '胁迫密码';

  @override
  String get security_duress_subtitle_enabled =>
      '已启用 · 被胁迫时进入独立的诱饵保险箱，真实数据不会解密';

  @override
  String get security_duress_subtitle_disabled =>
      '未启用 · 可设置应急密码，被胁迫时进入独立的诱饵保险箱';

  @override
  String get security_status_enabled => '已启用';

  @override
  String get security_status_disabled => '未启用';

  @override
  String get security_delete_password_title => '删除密码';

  @override
  String get security_delete_password_subtitle_enabled =>
      '已启用 · 输入即全量销毁主账号；界面伪装为空壳诱饵，无销毁提示';

  @override
  String get security_delete_password_subtitle_disabled =>
      '未启用 · 被胁迫时输入即全量销毁真实数据、备份与日志（不可恢复）';

  @override
  String get security_intrusion_log_title => '入侵与安全记录';

  @override
  String get security_intrusion_log_subtitle => '查看自毁、环境异常、完整性等本地事件';

  @override
  String get security_env_check_title => '环境检测';

  @override
  String get security_env_check_subtitle =>
      '手动深度检测 root 工具/管理器/系统属性/主动探测（只读展示）';

  @override
  String get security_reset_tamper_title => '重置防篡改保护状态';

  @override
  String get security_reset_tamper_subtitle => '校验失败或密钥丢失后重建；清除环境计数与自毁标记，不删除数据';

  @override
  String get security_reset_tamper_dialog_title => '重置防篡改保护状态？';

  @override
  String get security_reset_tamper_dialog_content =>
      '将重新写入一份可信的干净状态：清除环境异常计数与自毁标记。\n\n不会删除保险箱数据，也不会修改你的密码。仅在确认当前设备可信、且你了解此前出现过防篡改告警时继续；重置后，环境类“连续两次冷启动”计数将从头开始。';

  @override
  String get security_reset_tamper_confirm => '确认重置';

  @override
  String get security_reset_tamper_success => '已重置防篡改保护状态';

  @override
  String get security_reset_tamper_failed => '重置失败：系统密钥服务或存储暂不可用，请稍后重试';

  @override
  String get security_disguise_shell_title => '伪装壳';

  @override
  String get security_disguise_shell_subtitle => '10 套内置图标与名称';

  @override
  String get security_label_master_password => '主密码';

  @override
  String get security_label_new_password => '新密码';

  @override
  String security_policy_empty(Object label) {
    return '请输入$label';
  }

  @override
  String security_policy_too_short(Object label, Object min) {
    return '$label至少 $min 位';
  }

  @override
  String get security_policy_too_few_effective => '密码中有效字符过少，请减少空格或分隔符';

  @override
  String get security_policy_all_same => '密码几乎只有一个字符，请使用更随机的组合';

  @override
  String get security_policy_dominant_character => '密码中同一字符占比过高，请使用更随机的组合';

  @override
  String get security_policy_repeated_pattern => '密码是重复的短片段，请使用更随机的组合';

  @override
  String get security_policy_sequential_run => '密码是明显的连续升序或降序，请换一个更随机的密码';

  @override
  String get security_policy_keyboard_walk => '密码是常见的键盘走位序列，请换一个更随机的密码';

  @override
  String get security_policy_short_digits_only => '纯数字密码太短，容易被猜中；请加入字母或使用生成器';

  @override
  String get security_policy_common_password => '密码过于常见（包括简单的变形），请换一个或使用生成器';

  @override
  String get security_strength_rejected => '不符合要求';

  @override
  String get security_strength_weak => '弱';

  @override
  String get security_strength_fair => '一般';

  @override
  String get security_strength_strong => '强';

  @override
  String get security_score_section_device => '设备安全';

  @override
  String get security_score_section_app => '应用防护';

  @override
  String get security_score_section_file => '文件安全';

  @override
  String get security_score_grade_excellent => '安全';

  @override
  String get security_score_grade_good => '良好';

  @override
  String get security_score_grade_attention => '需关注';

  @override
  String get security_score_grade_risk => '风险';

  @override
  String get security_score_unreadable => '系统接口不可读取';

  @override
  String get security_score_vault_dir_unreadable => '无法读取保险箱目录';

  @override
  String get security_score_item_lock_title => '安全锁屏';

  @override
  String get security_score_item_lock_ok => '已设置 PIN / 图案 / 密码 / 生物识别锁屏';

  @override
  String get security_score_item_lock_bad => '未设置安全锁屏，设备丢失后可直接访问';

  @override
  String get security_score_item_lock_suggestion =>
      '设置安全锁屏（PIN / 图案 / 密码 / 生物识别）';

  @override
  String get security_score_item_encryption_title => '存储加密';

  @override
  String get security_score_item_encryption_ok => '系统报告存储已加密（FBE/FDE）';

  @override
  String get security_score_item_encryption_bad => '系统未报告存储已加密';

  @override
  String get security_score_item_encryption_suggestion => '确认系统存储加密已启用';

  @override
  String get security_score_item_adb_title => 'USB 调试';

  @override
  String get security_score_item_adb_ok => 'ADB 调试已关闭';

  @override
  String get security_score_item_adb_bad => 'ADB 调试已开启，连接电脑可获得高权限';

  @override
  String get security_score_item_adb_suggestion => '不使用调试时关闭开发者选项中的 USB 调试';

  @override
  String get security_score_item_dev_options_title => '开发者选项';

  @override
  String get security_score_item_dev_options_ok => '开发者选项已关闭';

  @override
  String get security_score_item_dev_options_bad => '开发者选项已开启（保留 2 分）';

  @override
  String get security_score_item_dev_options_suggestion => '日常使用建议关闭开发者选项';

  @override
  String get security_score_item_root_title => 'Root 迹象检测';

  @override
  String get security_score_item_root_ok =>
      '未发现 su 路径或 test-keys 迹象（best-effort）';

  @override
  String get security_score_item_root_bad =>
      '检测到 root 迹象（su 文件或 test-keys）；密盾不阻断使用，但风险上升';

  @override
  String get security_score_item_root_suggestion =>
      'Root 设备请确认来源可信，并注意 Keystore 可能被绕过的风险';

  @override
  String get security_score_item_screenshot_title => '截屏保护';

  @override
  String get security_score_item_screenshot_ok => '已开启 FLAG_SECURE / 敏感界面遮罩';

  @override
  String get security_score_item_screenshot_bad => '已关闭：最近任务/截屏可能暴露内容';

  @override
  String get security_score_item_screenshot_suggestion => '开启「截屏保护」';

  @override
  String get security_score_item_proximity_ok => '已开启：检测到遮挡时隐藏内容';

  @override
  String get security_score_item_proximity_bad => '已关闭：旁人靠近时不会自动隐藏';

  @override
  String get security_score_item_proximity_suggestion => '开启「接近感应防护」';

  @override
  String get security_score_item_auto_lock_title => '自动锁定时间';

  @override
  String security_score_item_auto_lock_detail(Object seconds) {
    return '$seconds 秒自动锁定';
  }

  @override
  String security_score_item_auto_lock_detail_long(Object seconds) {
    return '$seconds 秒自动锁定（偏长）';
  }

  @override
  String get security_score_item_auto_lock_suggestion =>
      '把自动锁定调到 30 秒以内（推荐 15 秒）';

  @override
  String get security_score_item_instant_lock_ok => '已开启：离开 App 立即要求解锁';

  @override
  String get security_score_item_instant_lock_bad => '未开启：按自动锁定时间等待';

  @override
  String get security_score_item_instant_lock_suggestion => '开启「切后台立即锁定」';

  @override
  String get security_score_item_blur_title => '模糊预览';

  @override
  String get security_score_item_blur_ok => '已开启：缩略图/查看器/通知遮罩模糊';

  @override
  String get security_score_item_blur_bad => '未开启：缩略图直接可辨认';

  @override
  String get security_score_item_blur_suggestion => '开启「模糊预览」';

  @override
  String get security_score_item_ime_ok => '已开启：密码输入时优先系统输入法（best-effort）';

  @override
  String get security_score_item_ime_bad => '已关闭：第三方输入法可能记录密码';

  @override
  String get security_score_item_ime_suggestion => '开启「自动切换系统输入法」';

  @override
  String get security_score_item_exif_title => '导出剥离 EXIF';

  @override
  String get security_score_item_exif_ok => '已开启：可解码 JPEG 导出时去除 EXIF/定位';

  @override
  String get security_score_item_exif_bad => '已关闭：导出图片可能保留拍摄位置';

  @override
  String get security_score_item_exif_suggestion => '开启「导出时剥离 EXIF」';

  @override
  String get security_score_item_duress_ok => '已设置：可用胁迫密码进入独立诱饵库';

  @override
  String get security_score_item_duress_bad => '未设置：被胁迫时没有诱饵入口';

  @override
  String get security_score_item_duress_suggestion => '如场景需要，设置胁迫密码（会创建独立诱饵库）';

  @override
  String get security_score_item_structure_title => '密文对象与缩略图完整';

  @override
  String security_score_structure_detail_ok(
    Object objectCount,
    Object thumbCount,
  ) {
    return '对象 $objectCount 个 / 缩略图 $thumbCount 个，缺失 0、非密文 0';
  }

  @override
  String security_score_structure_detail_bad(
    Object missing,
    Object nonCipher,
    num orphan,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      orphan,
      locale: localeName,
      other: '，孤儿密文 $orphan 个',
      zero: '',
    );
    return '缺失 $missing 项，非密文文件 $nonCipher 个$_temp0';
  }

  @override
  String get security_score_structure_suggestion =>
      '重新导入缺失条目或运行完整性检查；确认 objects/thumbs 下只有 .cbox 密文';

  @override
  String get security_score_item_meta_index_title => '元数据与索引';

  @override
  String security_score_meta_index_detail(Object index, Object meta) {
    return 'vault.meta $meta · index.enc $index';
  }

  @override
  String get security_status_present => '存在';

  @override
  String get security_status_missing => '缺失';

  @override
  String get security_status_loaded => '存在且已解密加载';

  @override
  String get security_status_not_loaded => '缺失/未加载';

  @override
  String get security_score_meta_index_suggestion => '检查保险箱元数据与索引；必要时从备份恢复';

  @override
  String get security_score_item_plaintext_title => '无明文残留';

  @override
  String get security_score_plaintext_detail_ok =>
      '对象/缩略图均为 .cbox；未发现图片/视频/文档明文扩展名';

  @override
  String security_score_plaintext_detail_bad(
    Object nonCipherCount,
    Object plaintextCount,
  ) {
    return '发现明文扩展名 $plaintextCount 个、非密文文件 $nonCipherCount 个';
  }

  @override
  String get security_score_plaintext_suggestion =>
      '清理保险箱目录中的明文/非 .cbox 文件；不要手动把解密内容放回 vault';

  @override
  String get security_score_item_temp_title => '无临时文件残留';

  @override
  String get security_score_temp_detail_ok => '未发现 .tmp / .part 残留';

  @override
  String security_score_temp_detail_bad(Object count) {
    return '发现 $count 个 .tmp / .part 残留';
  }

  @override
  String get security_score_temp_suggestion => '确认没有正在进行的导入/导出后，清理临时残留';

  @override
  String get security_score_item_backup_title => '备份时效';

  @override
  String get security_score_backup_none => '尚未创建整库备份';

  @override
  String security_score_backup_detail(Object days) {
    return '最近备份于 $days 天前';
  }

  @override
  String security_score_backup_detail_long(Object days) {
    return '最近备份于 $days 天前（较久）';
  }

  @override
  String get security_score_backup_suggestion => '在「数据与备份」中创建一份新的整库备份';

  @override
  String get security_tamper_dismiss_tooltip => '关闭提醒';

  @override
  String get security_env_check_running => '检测中…';

  @override
  String get security_env_check_start => '开始检测';

  @override
  String get security_env_check_retry => '重新检测';

  @override
  String get security_env_check_disclaimer =>
      '说明：本检测为只读探测，不执行任何清理/阻断操作，也不影响解锁与数据。检测结果仅供参考，不保证 100% 准确——隐藏 root（Magisk DenyList/Zygisk、改名/隐藏挂载等）可能绕过检测；「未发现」不代表设备一定未 root。';

  @override
  String get security_env_group_root => 'Root 痕迹（文件/目录）';

  @override
  String get security_env_group_manager => 'Root 管理器 / 相关应用';

  @override
  String get security_env_group_system => '系统签名与属性';

  @override
  String get security_env_group_probe => '主动探测';

  @override
  String get security_env_group_other => '其他';

  @override
  String security_env_hit_count(Object hit, Object total) {
    return '命中 $hit / $total';
  }

  @override
  String get security_env_hit => '命中';

  @override
  String get security_env_miss => '未命中';

  @override
  String get security_env_checking => '正在检测设备环境…';

  @override
  String security_env_summary_suspicious(Object count) {
    return '发现 $count 项 root/风险特征';
  }

  @override
  String get security_env_summary_unknown => '暂时无法确认设备环境';

  @override
  String get security_env_summary_clean => '未发现 root 迹象';

  @override
  String get security_env_summary_suspicious_detail =>
      '下列特征常见于已 root / 刷机 / 调试环境的设备。Root 会降低本机防护效果（如离线猜解、键盘记录、解锁后内存抓取），请确认设备来源可信。';

  @override
  String get security_env_channel_unavailable => '通道不可用';

  @override
  String security_env_summary_error_detail(Object error) {
    return '检测未能执行（$error）；不代表设备安全。';
  }

  @override
  String get security_env_summary_clean_detail =>
      '本次检测未发现常见 root 特征。检测结果仅供参考，不保证 100% 准确，可能漏报。';

  @override
  String get permission_page_title => '权限管理';

  @override
  String get permission_refresh_tooltip => '刷新权限状态';

  @override
  String get permission_intro =>
      '这里集中列出密盾会用到的系统能力，以及小米「其他权限」对应的系统入口。只有你点击「去开启」时才会弹出系统授权；系统特殊权限由系统权限页管理。拒绝权限不会影响保险箱解锁与本地加解密。';

  @override
  String get permission_section_system => '系统权限管理';

  @override
  String get permission_section_system_caption => '小米「其他权限」从这里打开';

  @override
  String get permission_system_all_title => '应用权限管理（系统）';

  @override
  String get permission_system_all_subtitle =>
      '打开小米「其他权限」/系统应用权限页：剪贴板、设备动作与方向、应用列表、媒体音量控制、桌面快捷方式、锁屏显示、后台弹出界面、动态壁纸服务、链式启动管理等。';

  @override
  String get permission_status_system_managed => '系统管理';

  @override
  String get permission_action_open => '打开';

  @override
  String get permission_system_app_details_title => '应用信息 / 电池与后台';

  @override
  String get permission_system_app_details_subtitle =>
      '自启动、省电策略、后台运行限制等由系统「应用信息」页管理。';

  @override
  String get permission_status_system => '系统';

  @override
  String get permission_section_requestable => '可主动申请的权限';

  @override
  String get permission_notifications_title => '通知权限';

  @override
  String get permission_notifications_subtitle_runtime =>
      '用于视频播放时显示通知栏 / 锁屏媒体控制与进度。不开启仍可正常在本机播放。';

  @override
  String get permission_notifications_subtitle_none =>
      '当前系统没有运行时通知权限；如通知被关闭，可到系统设置中重新允许。';

  @override
  String get permission_status_granted => '已允许';

  @override
  String get permission_status_denied => '未允许';

  @override
  String get permission_action_open_notification_settings => '打开通知设置';

  @override
  String get permission_action_open_app_settings => '打开应用设置';

  @override
  String get permission_action_go_enable => '去开启';

  @override
  String get permission_legacy_storage_title => '旧版存储读写权限';

  @override
  String get permission_legacy_storage_subtitle =>
      'Android 10 及以下用于删除导入的原文件与兼容旧目录访问。Android 11+ 已改用系统选择器授权，无需此权限。';

  @override
  String get permission_section_on_demand => '按次授权（无需常驻权限）';

  @override
  String get permission_info_album_title => '相册 / 视频导入';

  @override
  String get permission_info_album_subtitle =>
      '通过系统照片选择器只读取你本次勾选的项目，不会获得整个媒体库的访问权。';

  @override
  String get permission_info_files_title => '文件 / 文件夹导入';

  @override
  String get permission_info_files_subtitle =>
      '由系统文件选择器按次授予读取权限；删除原文件还需要来源支持写权限或系统删除确认。';

  @override
  String get permission_info_delete_title => '删除原文件';

  @override
  String get permission_info_delete_subtitle =>
      'Android 11+ 选择删除时会由系统弹出删除确认；取消/只读来源会保留原文件并明确提示。';

  @override
  String get permission_info_biometric_title => '生物识别确认';

  @override
  String get permission_info_biometric_subtitle =>
      '仅用于导出、永久删除等已解锁操作的二次确认，不会用作免密解锁入口。';

  @override
  String get permission_section_miui => '小米「其他权限」逐项说明';

  @override
  String get permission_section_miui_caption => '点按任一项打开系统权限页';

  @override
  String get permission_clipboard_title => '剪贴板（读取 / 写入）';

  @override
  String get permission_clipboard_subtitle => '复制密码、文本等使用系统剪贴板；具体开关在系统权限页';

  @override
  String get permission_motion_title => '获取设备动作与方向';

  @override
  String get permission_motion_subtitle => '接近感应防护会读取距离传感器；具体开关在系统权限页';

  @override
  String get permission_app_list_title => '获取应用列表';

  @override
  String get permission_app_list_subtitle => '伪装壳形象为内置原创图标清单；系统页可查看/管理';

  @override
  String get permission_media_volume_title => '媒体音量控制';

  @override
  String get permission_media_volume_subtitle =>
      '视频手势调节媒体音量（MODIFY_AUDIO_SETTINGS，安装时授予）';

  @override
  String get permission_shortcut_title => '桌面快捷方式';

  @override
  String get permission_shortcut_subtitle => '本 App 不创建桌面快捷方式；可在系统权限页查看';

  @override
  String get permission_lock_screen_title => '锁屏显示';

  @override
  String get permission_lock_screen_subtitle => '媒体播放通知/锁屏媒体控制由系统权限中心管理';

  @override
  String get permission_background_popup_title => '后台弹出界面';

  @override
  String get permission_background_popup_subtitle =>
      '本 App 不申请后台弹出界面；PiP 小窗使用系统画中画能力';

  @override
  String get permission_wallpaper_title => '动态壁纸服务';

  @override
  String get permission_wallpaper_subtitle => '本 App 不提供动态壁纸服务';

  @override
  String get permission_chain_launch_title => '链式启动管理';

  @override
  String get permission_chain_launch_subtitle => '本 App 不申请关联启动/链式启动；可在系统权限页查看';

  @override
  String get permission_sms_nfc_title => '短信 / 彩信 / 附近设备';

  @override
  String get permission_sms_nfc_subtitle => '本 App 不申请短信、彩信或附近设备权限';

  @override
  String get permission_status_not_requested => '不申请';

  @override
  String get permission_section_restrained => '不申请的敏感权限';

  @override
  String get permission_restrained_title => '保持克制';

  @override
  String get permission_restrained_subtitle =>
      '不申请悬浮窗、后台弹窗、无障碍、设备管理、通讯录、定位、相机或麦克风权限。';

  @override
  String get permission_action_open_system_notification_settings => '打开系统通知设置';

  @override
  String permission_footer_sdk(Object sdk) {
    return '当前 Android API $sdk。权限状态会随系统设置变化，返回此页时自动刷新。';
  }

  @override
  String get permission_footer_unsupported => '当前环境不支持查询系统权限状态（桌面/测试会自动降级）。';

  @override
  String get permission_action_requesting => '请求中…';

  @override
  String get settings_off => '关闭';

  @override
  String get settings_default => '默认';

  @override
  String get settings_appearance_title => '外观';

  @override
  String get settings_theme_section_title => '主题';

  @override
  String get settings_theme_mode_title => '主题模式';

  @override
  String get settings_theme_mode_description => '选择界面外观；跟随系统会随系统深色模式自动切换';

  @override
  String get settings_theme_light => '浅色';

  @override
  String get settings_theme_light_subtitle => '默认白色背景';

  @override
  String get settings_theme_dark => '深色';

  @override
  String get settings_theme_dark_subtitle => '默认黑色背景';

  @override
  String get settings_theme_follow_system => '跟随系统';

  @override
  String get settings_theme_follow_system_subtitle => '随系统深色模式自动切换';

  @override
  String get settings_dark_schedule_title => '深色时间表';

  @override
  String get settings_dark_schedule_on_subtitle => '到点自动切换深色，支持跨午夜';

  @override
  String get settings_dark_schedule_off_subtitle => '关闭（按主题模式）';

  @override
  String get settings_dark_schedule_from_title => '深色开始时间';

  @override
  String get settings_dark_schedule_from_description => '到点自动进入深色模式（支持跨午夜）';

  @override
  String get settings_dark_schedule_to_title => '深色结束时间';

  @override
  String get settings_dark_schedule_to_description => '到点自动切回浅色 / 跟随系统';

  @override
  String get settings_interface_section_title => '界面';

  @override
  String get settings_glass_title => '液态玻璃';

  @override
  String get settings_glass_description =>
      '完整档高光/折射更丰富但更耗 GPU；轻量档保留玻璃胶囊与弹簧，更流畅';

  @override
  String get settings_glass_full => '完整';

  @override
  String get settings_glass_full_subtitle => '高光/内容折射更丰富，高刷设备更佳';

  @override
  String get settings_glass_lite => '轻量';

  @override
  String get settings_glass_lite_subtitle => '推荐 · 流畅优先';

  @override
  String get settings_grid_columns_title => '网格列数';

  @override
  String get settings_grid_columns_description => '也可在网格上双指捏合快速调整';

  @override
  String settings_grid_columns_value(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 列',
      one: '1 列',
    );
    return '$_temp0';
  }

  @override
  String get settings_grid_corner_title => '网格圆角';

  @override
  String get settings_grid_corner_description => '图片/视频缩略图卡片的圆角大小';

  @override
  String get settings_grid_corner_option_square_subtitle => '更方正';

  @override
  String get settings_grid_corner_option_default_subtitle => '默认（推荐）';

  @override
  String get settings_grid_corner_option_round_subtitle => '更圆润';

  @override
  String get settings_grid_spacing_title => '网格间距';

  @override
  String get settings_grid_spacing_description => '相邻缩略图之间的留白';

  @override
  String get settings_grid_spacing_option_compact_subtitle => '更紧凑';

  @override
  String get settings_grid_spacing_option_spacious_subtitle => '更疏朗';

  @override
  String get settings_thumb_quality_title => '缩略图质量';

  @override
  String get settings_thumb_quality_description => '对之后导入的图片/视频缩略图生效';

  @override
  String get settings_thumb_quality_option_memory_subtitle => '更省内存';

  @override
  String get settings_thumb_quality_option_balanced_subtitle => '平衡（推荐）';

  @override
  String get settings_thumb_quality_option_sharp_subtitle => '更清晰，占内存更多';

  @override
  String get settings_timeline_grouped_title => '时间轴分组';

  @override
  String get settings_timeline_grouped_subtitle => '按年 → 日分组展示';

  @override
  String get settings_haptic_title => '触感反馈';

  @override
  String get settings_haptic_subtitle => '选择、多选等操作的触觉反馈';

  @override
  String get settings_haptic_strength_title => '触感强度';

  @override
  String get settings_haptic_light => '轻';

  @override
  String get settings_haptic_medium => '中';

  @override
  String get settings_haptic_heavy => '强';

  @override
  String get settings_reduce_motion_title => '减少动效';

  @override
  String get settings_reduce_motion_subtitle =>
      '取消位移/缩放/弹簧；Tab 切页与页面进入/返回仅保留淡化（约 100–300ms）';

  @override
  String get settings_page_transition_title => '页面切换动效';

  @override
  String get settings_page_transition_subtitle =>
      '底部 Tab 切换与页面进入/返回的过渡风格；减少动效开启时统一退化为淡化';

  @override
  String get settings_page_transition_description => '底部 Tab 切换与页面进入/返回的过渡风格';

  @override
  String get settings_page_transition_fade => '淡入淡出';

  @override
  String get settings_page_transition_fade_subtitle => '旧页淡出、新页淡入叠加（推荐）';

  @override
  String get settings_page_transition_slide => '滑动';

  @override
  String get settings_page_transition_slide_subtitle => '新页从右滑入、旧页左移';

  @override
  String get settings_page_transition_zoom => '缩放淡入';

  @override
  String get settings_page_transition_zoom_subtitle => '新页轻微缩放 + 淡入';

  @override
  String get settings_album_section_title => '相册分类';

  @override
  String get settings_capsule_manager_title => '分类胶囊管理';

  @override
  String get settings_capsule_manager_subtitle => '显示/隐藏预设 · 排序 · 新建自定义筛选胶囊';

  @override
  String get settings_security_title => '安全';

  @override
  String get settings_auto_lock_title => '自动锁定';

  @override
  String get settings_auto_lock_description =>
      '切到后台后经过该时间自动锁定；导入/导出、画中画或后台播放进行中会延后锁定';

  @override
  String settings_seconds_value(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds 秒',
      one: '1 秒',
    );
    return '$_temp0';
  }

  @override
  String settings_minutes_value(num minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes 分钟',
      one: '1 分钟',
    );
    return '$_temp0';
  }

  @override
  String get settings_screenshot_protection_title => '截屏保护';

  @override
  String get settings_screenshot_protection_subtitle =>
      '禁止截屏与最近任务预览；解锁/密码页面始终受保护';

  @override
  String get settings_preview_veil_title => '预览遮挡';

  @override
  String get settings_preview_veil_description =>
      '遮挡缩略图内容防肩窥；截图防泄由截屏保护（FLAG_SECURE）负责';

  @override
  String get settings_preview_veil_off_subtitle => '缩略图原样显示';

  @override
  String get settings_preview_veil_mosaic => '马赛克';

  @override
  String get settings_preview_veil_mosaic_option => '马赛克（推荐）';

  @override
  String get settings_preview_veil_mosaic_subtitle => '硬边像素块遮挡，几乎零 GPU 开销';

  @override
  String get settings_preview_veil_mosaic_soft => '软边马赛克';

  @override
  String get settings_preview_veil_mosaic_soft_subtitle => '柔和像素块遮挡，零 GPU 开销';

  @override
  String get settings_preview_veil_block => '色块化';

  @override
  String get settings_preview_veil_block_subtitle => '纯色块拼贴，遮挡更强、解码更省';

  @override
  String get settings_preview_veil_smear => '涂抹';

  @override
  String get settings_preview_veil_smear_subtitle => '流动涂抹遮挡，一次性处理无持续开销';

  @override
  String get settings_preview_veil_oil => '油画';

  @override
  String get settings_preview_veil_oil_subtitle => '油画色块遮挡，一次性处理无持续开销';

  @override
  String get settings_preview_veil_halftone => '半色调';

  @override
  String get settings_preview_veil_halftone_subtitle => '彩色网点遮挡，一次性处理无持续开销';

  @override
  String get settings_preview_veil_blur => '高斯模糊';

  @override
  String get settings_preview_veil_blur_subtitle => '更柔和的小纹理模糊，开销略高';

  @override
  String get settings_strip_exif_title => '导出时剥离 EXIF';

  @override
  String get settings_strip_exif_subtitle =>
      '≤64MB 且可解码的 JPEG 重编码去除 EXIF/定位；其他格式原样导出';

  @override
  String get settings_change_password_title => '修改主密码';

  @override
  String get settings_change_password_subtitle => '验证原密码后设置新密码';

  @override
  String get settings_lock_now_title => '立即锁定';

  @override
  String get settings_lock_now_subtitle => '关闭会话并清除内存密钥';

  @override
  String get settings_playback_page_title => '播放与查看器';

  @override
  String get settings_playback_section_title => '播放';

  @override
  String get settings_default_speed_title => '默认倍速';

  @override
  String get settings_default_speed_description => '新打开视频时的初始播放速度';

  @override
  String get settings_long_press_speed_title => '长按倍速';

  @override
  String get settings_long_press_speed_description => '播放中长按画面时的临时播放速度，松手恢复';

  @override
  String get settings_long_press_speed_default_label => '默认（3.0x）';

  @override
  String get settings_long_press_speed_default_value => '3.0x（默认）';

  @override
  String get settings_intro_skip_title => '片头跳过';

  @override
  String get settings_intro_skip_description => '打开视频且没有合法续播点时，自动从该秒数开始播放';

  @override
  String get settings_end_skip_title => '片尾跳过';

  @override
  String get settings_end_skip_description => '临近结尾时自动跳到下一集（需开启自动连播；单集循环优先）';

  @override
  String get settings_auto_play_next_title => '自动连播';

  @override
  String get settings_remember_position_title => '记忆播放位置';

  @override
  String get settings_seek_step_title => '快进 / 快退步长';

  @override
  String get settings_seek_step_subtitle => '双击画面或使用控制条快进/快退时的步长，画中画按钮同步生效';

  @override
  String get settings_background_play_title => '后台播放';

  @override
  String get settings_background_play_subtitle =>
      '画中画始终继续；开启后切到后台也继续（与其他 App 混音、互不抢焦点）';

  @override
  String get settings_pip_title => '画中画小窗';

  @override
  String get settings_pip_subtitle => '播放中按 Home 自动进入小窗（PIP）';

  @override
  String get settings_mute_start_title => '静音启动';

  @override
  String get settings_mute_start_subtitle => '每次打开新视频先静音，进入播放器后可手动开启声音';

  @override
  String get settings_remember_brightness_title => '记住播放亮度';

  @override
  String get settings_remember_brightness_subtitle =>
      '打开视频时恢复上次播放器窗口亮度；关闭后不跨次恢复';

  @override
  String get settings_loudness_boost_title => '响度增强';

  @override
  String get settings_loudness_boost_subtitle =>
      '经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持';

  @override
  String get settings_loudness_boost_description =>
      '经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持，需以实际听感为准';

  @override
  String get settings_viewer_section_title => '查看器';

  @override
  String get settings_viewer_dim_title => '查看器留白浓度';

  @override
  String get settings_viewer_dim_description => '图片外背景的遮罩浓度；数值越低越能透出下层界面';

  @override
  String get settings_viewer_dim_option_full_subtitle => '不透视下层界面';

  @override
  String get settings_viewer_dim_option_more_subtitle => '透视更多背景';

  @override
  String get settings_gesture_hints_title => '查看器手势提示';

  @override
  String get settings_gesture_hints_subtitle => '打开查看器时短暂显示手势说明';

  @override
  String get settings_film_strip_title => '底部胶片条';

  @override
  String get settings_film_strip_subtitle => '图片查看器底部显示可滑动的缩略图条';

  @override
  String get settings_double_tap_zoom_title => '双击缩放倍率';

  @override
  String get settings_double_tap_zoom_description => '在图片查看器双击画面时放大到的倍率';

  @override
  String get settings_data_title => '数据与备份';

  @override
  String get settings_data_title_decoy => '数据';

  @override
  String get settings_import_ask_delete_title => '导入后询问删除原文件';

  @override
  String get settings_import_ask_delete_subtitle =>
      '成功导入后提供「保留 / 删除」选择；删除时显示进度，失败或隔离文件保留';

  @override
  String get settings_large_file_threshold_title => '大文件筛选阈值';

  @override
  String get settings_large_file_threshold_subtitle => '「大文件」筛选胶囊使用的体积阈值';

  @override
  String get settings_full_backup_title => '整库备份（CBBX）';

  @override
  String get settings_full_backup_subtitle => '创建整库备份 / 从备份恢复';

  @override
  String get settings_storage_analysis_subtitle => '分类占用、回收站与密文占盘';

  @override
  String get settings_recycle_retention_title => '回收站保留期';

  @override
  String get settings_recycle_retention_subtitle => '到期项目会在下次解锁或修改保留期时自动彻底删除';

  @override
  String get settings_recycle_retention_description =>
      '到期项目将自动彻底删除且无法恢复；缩短保留期会立即清理已超期的项目';

  @override
  String get settings_recycle_retention_option_faster_subtitle => '更快释放空间';

  @override
  String settings_days_value(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
      one: '1 天',
    );
    return '$_temp0';
  }

  @override
  String settings_recycle_subtitle(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
      one: '1 天',
    );
    return '到期自动清理 · 保留 $_temp0';
  }

  @override
  String get settings_dedup_clean_subtitle => '完全重复 / 相似图片';

  @override
  String get settings_about_title => '关于';

  @override
  String get settings_about_version_title => '版本';

  @override
  String get settings_about_app_name => '密盾 CipherShield';

  @override
  String get settings_about_license_title => '开源许可';

  @override
  String get settings_about_license_subtitle => 'SecLists 等第三方组件许可（MIT）';

  @override
  String get settings_about_legalese => '本地加密保险箱';

  @override
  String get settings_about_guide_title => '加密方式 · 交互式图解';

  @override
  String get settings_about_guide_summary =>
      '5 步看懂：主密码 → Argon2id → VMK → 每对象 DEK → 密文/销毁';

  @override
  String get settings_about_step_master_password => '主密码';

  @override
  String get settings_about_step_ciphertext => '密文';

  @override
  String get settings_about_guide_hint =>
      '点按进入交互页：可切换 5 个步骤，查看每一步的密钥链、算法与安全边界。';

  @override
  String setup_step_indicator(Object step) {
    return '步骤 $step / 3';
  }

  @override
  String get setup_next_button => '下一步';

  @override
  String get setup_finish_button => '完成创建';

  @override
  String get setup_title => '设置主密码';

  @override
  String get setup_password_intro => '主密码是解密的唯一根。忘记密码将无法找回数据，只能通过恢复密钥恢复。';

  @override
  String setup_password_hint(Object min) {
    return '主密码（至少 $min 位，避免常见口令和简单模式）';
  }

  @override
  String get setup_confirm_password_hint => '再次输入主密码';

  @override
  String get setup_mismatch_error => '两次输入的主密码不一致';

  @override
  String setup_generator_filled_notice(Object length) {
    return '已生成并填入 $length 位随机密码（内容已隐藏）；请先复制保存，离开后无法再次查看。';
  }

  @override
  String get setup_generator_failed_notice => '生成失败，请重试或手动输入强密码';

  @override
  String get setup_copy_done_notice => '已复制到剪贴板；可能被其他应用或输入法读取，使用后请尽快清除剪贴板。';

  @override
  String get setup_copy_failed_notice => '复制失败，请重试；复制成功前请勿继续';

  @override
  String setup_create_failed(Object message) {
    return '创建失败：$message';
  }

  @override
  String get setup_create_failed_fallback => '请重试';

  @override
  String get setup_recovery_title => '保存恢复密钥';

  @override
  String get setup_recovery_intro => '恢复密钥只展示这一次。它是忘记主密码后找回数据的唯一方式，请抄写并离线保存。';

  @override
  String get setup_recovery_saved_confirm => '我已抄写并妥善保存恢复密钥';

  @override
  String get setup_kdf_title => '密钥派生强度';

  @override
  String get setup_kdf_intro => 'Argon2id 让离线爆破成本尽可能高；设备首次创建时会自动校准耗时。';

  @override
  String get setup_kdf_standard_title => '标准档（推荐）';

  @override
  String get setup_kdf_standard_tag => '推荐';

  @override
  String get setup_kdf_standard_desc =>
      'Argon2id · 256 MiB · t=4 · p=2，解锁约 1–2 秒';

  @override
  String get setup_kdf_low_title => '低配档';

  @override
  String get setup_kdf_low_desc =>
      'Argon2id · 32 MiB · t=3 · p=1，低内存设备可选，抗爆破能力较弱';

  @override
  String get setup_hardware_binding_title => '本机硬件绑定';

  @override
  String get setup_hardware_binding_desc =>
      '创建时自动用 Android Keystore 保护主密钥；换机、卸载重装或清除应用数据后，主密码不再可用，需用恢复密钥重置主密码。';

  @override
  String get lock_local_only_badge => '仅本机';

  @override
  String get lock_welcome_title => '欢迎回来';

  @override
  String get lock_locked_title => '账户已锁定';

  @override
  String get lock_subtitle => '输入主密码，解锁你的本地加密保险箱';

  @override
  String get lock_locked_subtitle => '尝试次数过多，账户已锁定；请用恢复密钥重置主密码后重新解锁。数据未被删除。';

  @override
  String get lock_password_card_title => '输入主密码';

  @override
  String get lock_password_hint => '请输入主密码';

  @override
  String get lock_password_error => '密码错误';

  @override
  String lock_retry_countdown(Object seconds) {
    return '请 $seconds 秒后重试';
  }

  @override
  String get lock_unlock_button => '解锁';

  @override
  String get lock_recover_reset_button => '用恢复密钥恢复并重置';

  @override
  String get lock_recover_reset_hint => '恢复密钥重置主密码后可立即重新解锁，数据不受影响';

  @override
  String get lock_recover_button => '用恢复密钥恢复';

  @override
  String get lock_footer_trust => 'AES-256-GCM · Argon2id · 数据仅保存在本机';

  @override
  String get lock_root_warning_title => '检测到设备可能存在 root 风险';

  @override
  String get lock_root_warning_desc =>
      '发现 su / Magisk / test-keys 等特征。检测结果仅供参考，不保证 100% 准确，可能误报或漏报。Root 设备可能降低本机防护效果，请确认设备可信后再输入主密码。';

  @override
  String get lock_root_checking => '设备环境检测中…检测结果仅供参考，不保证 100% 准确。';

  @override
  String get lock_root_unavailable => '安全提示：暂时无法确认设备环境；检测结果仅供参考，不保证 100% 准确。';

  @override
  String get lock_root_none_found =>
      '安全提示：未发现 root 迹象；检测结果仅供参考，不保证 100% 准确，可能漏报。';

  @override
  String get recovery_page_title => '恢复密钥恢复';

  @override
  String get recovery_key_input_desc => '输入 64 位恢复密钥（8 组 × 8 位十六进制），可忽略横线与大小写。';

  @override
  String get recovery_new_password_title => '设置新主密码';

  @override
  String get recovery_new_password_desc =>
      '恢复后需设置新主密码并重新绑定本机硬件密钥；旧主密码随即失效。已加密的数据不会被改写。';

  @override
  String recovery_new_password_hint(Object min) {
    return '新主密码（至少 $min 位，避免常见口令和简单模式）';
  }

  @override
  String get recovery_confirm_password_hint => '再次输入新主密码';

  @override
  String get recovery_mismatch_error => '两次输入的新主密码不一致';

  @override
  String get recovery_footer_note =>
      '恢复密钥只用于重建保险箱访问权，不会修改已加密的数据；换机或本机硬件密钥丢失后，请在此重置主密码并重新绑定本机。';

  @override
  String get recovery_error_invalid_key => '恢复密钥无效';

  @override
  String get recovery_error_reset_failed => '重置失败，请重试';

  @override
  String get recovery_only_hint =>
      '下次解锁仍需恢复密钥；硬件恢复后请回此页重置主密码并重新绑定本机。当前可先仅恢复访问以导出数据。';

  @override
  String get recovery_only_button => '仅恢复访问（不重置主密码）';

  @override
  String get recovery_reset_button => '验证并重置主密码';

  @override
  String get video_speed_title => '播放速度';

  @override
  String get video_speed_description =>
      '立即应用到当前视频，并作为之后打开视频的默认速度。长按倍速松手后也恢复到此速度。';

  @override
  String get video_speed_slow => '慢放';

  @override
  String get video_speed_normal => '正常';

  @override
  String get video_speed_browse => '快速浏览';

  @override
  String get video_media_title => '密盾 · 加密视频';

  @override
  String get video_error_vault_locked => '保险箱未解锁';

  @override
  String video_error_playback(Object error) {
    return '无法播放：$error';
  }

  @override
  String get video_album_none => '未加入相簿';

  @override
  String video_album_names(Object names) {
    return '相簿：$names';
  }

  @override
  String get video_tooltip_move_to_album => '移入相簿';

  @override
  String get video_tooltip_export => '导出文件';

  @override
  String get video_tooltip_fill => '铺满显示 · 点击切回适应';

  @override
  String get video_tooltip_fit => '适应显示 · 点击切换铺满';

  @override
  String get video_tooltip_previous => '上一集';

  @override
  String video_tooltip_rewind(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds 秒',
    );
    return '快退 $_temp0';
  }

  @override
  String get video_tooltip_play => '播放';

  @override
  String get video_tooltip_pause => '暂停';

  @override
  String video_tooltip_forward(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds 秒',
    );
    return '快进 $_temp0';
  }

  @override
  String get video_tooltip_next => '下一集';

  @override
  String get video_tooltip_mute => '静音';

  @override
  String get video_tooltip_unmute => '取消静音';

  @override
  String get video_tooltip_loop_off => '单集循环';

  @override
  String get video_tooltip_loop_on => '取消单集循环';

  @override
  String get video_tooltip_pip => '画中画';

  @override
  String get video_locating => '定位中…';

  @override
  String video_time_fine(Object time) {
    return '精细 $time';
  }

  @override
  String get video_hud_max => '最大';

  @override
  String get video_hud_min => '最小';

  @override
  String get viewer_item_undecryptable => '无法解密该条目';

  @override
  String viewer_decrypt_error(Object error) {
    return '解密失败：$error';
  }

  @override
  String get viewer_empty => '没有可查看的图片';

  @override
  String viewer_top_counter(Object current, Object size, Object total) {
    return '$current/$total · $size';
  }

  @override
  String get viewer_gesture_hint => '画面内左右滑翻页 · 两侧箭头/点按 · 下滑关闭';

  @override
  String get viewer_previous_image => '上一张';

  @override
  String get viewer_next_image => '下一张';

  @override
  String get viewer_favorite_add => '收藏';

  @override
  String get viewer_favorite_remove => '取消收藏';

  @override
  String get viewer_add_to_album => '添加到相簿…';

  @override
  String get viewer_rename => '重命名';

  @override
  String get viewer_view_info => '查看信息';

  @override
  String get viewer_edit_image => '编辑图片';

  @override
  String get viewer_edit_image_description => '裁剪、旋转、调色、滤镜与涂鸦';

  @override
  String get viewer_edit_source_unreadable => '无法读取原图，暂时不能编辑';

  @override
  String get viewer_export_file => '导出文件…';

  @override
  String get viewer_export_file_tooltip => '导出文件';

  @override
  String get viewer_export_description => '选择保存位置，流式解密导出';

  @override
  String get viewer_move_to_trash => '移入回收站';

  @override
  String get viewer_info_title => '条目信息';

  @override
  String get viewer_info_file_name => '文件名';

  @override
  String get viewer_info_size => '大小';

  @override
  String get viewer_info_dimensions => '尺寸';

  @override
  String get viewer_info_import_time => '导入时间';

  @override
  String get viewer_info_album => '相簿';

  @override
  String get viewer_info_album_none => '未加入相簿';

  @override
  String get viewer_info_album_separator => '、';

  @override
  String get viewer_info_note => '备注';

  @override
  String get viewer_info_note_none => '无';

  @override
  String get viewer_info_type => '类型';

  @override
  String get viewer_info_binary_preview => '二进制文件 / 暂不支持内置预览';

  @override
  String get viewer_info_source_path => '来源路径';

  @override
  String viewer_editor_open_error(Object error) {
    return '无法打开图片：$error';
  }

  @override
  String viewer_editor_process_error(Object error) {
    return '处理失败，请重试：$error';
  }

  @override
  String get viewer_editor_discard_title => '放弃此次编辑？';

  @override
  String get viewer_editor_discard_message => '尚未保存的调整、裁剪和涂鸦都会丢失，保险箱中的原图不会受影响。';

  @override
  String get viewer_editor_continue_editing => '继续编辑';

  @override
  String get viewer_editor_discard => '放弃';

  @override
  String get viewer_editor_save_locked => '保险箱已锁定，无法保存编辑副本';

  @override
  String viewer_editor_save_error(Object error) {
    return '保存失败：$error';
  }

  @override
  String get viewer_editor_save_interrupted => '保险箱已锁定，编辑结果未保存';

  @override
  String get viewer_editor_stage_render => '正在渲染全分辨率图像…';

  @override
  String get viewer_editor_stage_encrypt => '正在加密写入保险箱…';

  @override
  String get viewer_editor_back => '返回';

  @override
  String get viewer_editor_undo => '撤销';

  @override
  String get viewer_editor_redo => '重做';

  @override
  String get viewer_editor_save => '保存';

  @override
  String get viewer_editor_unavailable => '图片不可用';

  @override
  String get viewer_editor_retry => '重试';

  @override
  String get viewer_editor_tool_adjust => '调整';

  @override
  String get viewer_editor_tool_filter => '滤镜';

  @override
  String get viewer_editor_tool_crop => '裁剪';

  @override
  String get viewer_editor_tool_draw => '涂鸦';

  @override
  String get viewer_editor_tool_transform => '旋转';

  @override
  String get viewer_editor_color_adjust => '色彩调整';

  @override
  String get viewer_editor_adjust_reset => '重置';

  @override
  String get viewer_editor_adjust_brightness => '亮度';

  @override
  String get viewer_editor_adjust_contrast => '对比度';

  @override
  String get viewer_editor_adjust_saturation => '饱和度';

  @override
  String get viewer_editor_adjust_warmth => '色温';

  @override
  String get viewer_editor_crop_ratio_title => '裁剪比例';

  @override
  String get viewer_editor_crop_free => '自由';

  @override
  String get viewer_editor_crop_original => '原始';

  @override
  String get viewer_editor_crop_hint => '拖动四角调整范围，拖动框内移动位置。';

  @override
  String get viewer_editor_crop_apply => '应用裁剪';

  @override
  String get viewer_editor_brush_color => '画笔颜色';

  @override
  String get viewer_editor_brush_size => '笔触粗细';

  @override
  String get viewer_editor_brush_thin => '细';

  @override
  String get viewer_editor_brush_medium => '中';

  @override
  String get viewer_editor_brush_thick => '粗';

  @override
  String get viewer_editor_draw_hint => '在图片上拖动即可涂鸦；松开完成一笔，可用右上角撤销/重做。';

  @override
  String get viewer_editor_rotate_left => '向左旋转 90°';

  @override
  String get viewer_editor_rotate_right => '向右旋转 90°';

  @override
  String get viewer_editor_flip_h => '水平翻转';

  @override
  String get viewer_editor_flip_v => '垂直翻转';

  @override
  String get viewer_editor_transform_hint => '旋转与翻转可任意组合；原图保持不变，保存时生成新的加密副本。';

  @override
  String get viewer_editor_saving_title => '正在保存编辑副本';

  @override
  String get viewer_editor_saving_note => '原图不会被覆盖。';

  @override
  String get viewer_pdf_empty => 'PDF 数据为空，无法预览';

  @override
  String viewer_pdf_total_pages(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '共 $count 页',
    );
    return '$_temp0';
  }

  @override
  String viewer_pdf_page_indicator(Object page, Object total) {
    return '第 $page / $total 页';
  }

  @override
  String get backup_title => '整库备份与恢复';

  @override
  String get backup_clear_data_warning =>
      '备份保存在应用内部存储，系统「清除应用数据」或卸载会一并删除；请定期导出到系统文件夹/云盘保存。';

  @override
  String get backup_format_description =>
      'CBBX v1 整库备份：包含 vault.meta、index.enc、全部密文对象与缩略图。备份仅由主密码保护（不含硬件绑定）：换机、清除数据或本机硬件密钥失效后，主密码可直接恢复；请妥善保管备份文件与主密码。⚠ 备份可被离线爆破主密码（仅 Argon2id 口令门槛），请设置强主密码。';

  @override
  String get backup_hardware_hint =>
      '恢复到本机后，首次解锁成功会自动重建硬件绑定（新的硬件密钥随机会话密钥）。旧版 v1 备份同样仅由主密码保护，可直接恢复；旧版 App 不能解锁新格式备份。';

  @override
  String backup_last_backup_at(Object time) {
    return '上次成功备份：$time';
  }

  @override
  String get backup_last_none => '尚未备份';

  @override
  String get backup_create_button => '创建整库备份';

  @override
  String get backup_export_latest_button => '导出最新备份到系统文件夹';

  @override
  String get backup_list_title => '可用的备份';

  @override
  String get backup_list_empty => '暂无备份';

  @override
  String get backup_restore_tip => '提示：恢复前请先保存当前保险箱的备份；恢复操作会替换当前数据。';

  @override
  String get backup_action_export => '导出';

  @override
  String get backup_delete_action => '删除备份';

  @override
  String backup_init_failed(Object error) {
    return '初始化失败：$error';
  }

  @override
  String get backup_status_creating => '正在生成解绑备份…';

  @override
  String backup_status_backup_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return '正在备份 $percent%（$current / $total）';
  }

  @override
  String backup_status_backup_done(Object after, Object before, Object count) {
    return '备份完成：$count 个文件，$before → $after；备份仍在应用内部存储，请导出到系统文件夹/云盘保存';
  }

  @override
  String backup_snack_created(Object path) {
    return '整库备份完成：$path\n备份保存在应用内部存储，系统「清除应用数据」或卸载会一并删除，请导出到系统文件夹/云盘保存。';
  }

  @override
  String backup_status_failed(Object error) {
    return '备份失败：$error';
  }

  @override
  String get backup_restore_title => '从备份恢复整库？';

  @override
  String backup_restore_content(Object fileName) {
    return '将用备份 $fileName 替换当前整个保险箱，当前会话会立即锁定。\n\n恢复后请用「备份创建时」的主密码 / 恢复密钥 / 胁迫密码解锁。\n备份仅由主密码保护（不含硬件绑定）：换机、卸载重装、清除应用数据后，用备份创建时的主密码即可直接恢复；恢复成功首次解锁会自动重建本机硬件绑定。\n⚠ 备份可被离线爆破主密码，请妥善保管备份文件与主密码。\n此操作会覆盖当前所有数据，无法撤销。';
  }

  @override
  String get backup_restore_confirm => '确认恢复';

  @override
  String get backup_status_restoring => '正在校验并恢复…';

  @override
  String backup_status_restore_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return '正在恢复 $percent%（$current / $total）';
  }

  @override
  String get backup_snack_restored =>
      '恢复完成，请用备份的主密码解锁；若密码无法解锁，请用恢复密钥重置（本机硬件密钥可能不匹配）';

  @override
  String get backup_error_truncated => '恢复失败：backup truncated（备份不完整）';

  @override
  String backup_status_restore_failed(Object error) {
    return '恢复失败：$error';
  }

  @override
  String backup_export_missing(Object fileName) {
    return '导出失败：备份文件已不存在：$fileName';
  }

  @override
  String get backup_status_pick_location => '请选择导出保存位置…';

  @override
  String backup_status_export_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return '正在导出 $percent%（$current / $total）';
  }

  @override
  String backup_status_export_done(Object dest, Object size) {
    return '导出完成：$dest（$size）\n导出的副本在系统文件夹/云盘，清除应用数据不会影响它。';
  }

  @override
  String backup_snack_exported(Object dest) {
    return '备份已导出到：$dest';
  }

  @override
  String get backup_delete_title => '删除这份备份？';

  @override
  String backup_delete_content(Object fileName, Object size) {
    return '$fileName\n大小：$size\n\n将对该备份做 3 遍覆写（随机→零→随机）后删除，降低被恢复工具找回的概率；当前保险箱里的数据不受影响。';
  }

  @override
  String backup_status_deleted(Object fileName) {
    return '已删除备份：$fileName';
  }

  @override
  String backup_status_delete_failed(Object error) {
    return '删除备份失败：$error';
  }

  @override
  String get backup_verify_master_title => '验证主密码';

  @override
  String get backup_verify_master_hint => '输入主密码，生成仅由主密码保护的备份';

  @override
  String backup_biometric_confirm(Object fileName) {
    return '确认导出「$fileName」？';
  }

  @override
  String get backup_export_cancelled => '已取消导出';

  @override
  String get backup_progress_title_exporting => '正在导出';

  @override
  String get backup_status_preparing => '准备导出…';

  @override
  String backup_progress_bytes(Object current, Object total) {
    return '已导出 $current / $total';
  }

  @override
  String get backup_progress_hint => '正在流式解密到目标位置，请勿锁屏或退出。';

  @override
  String get backup_title_done => '导出完成';

  @override
  String get backup_title_failed => '导出失败';

  @override
  String backup_result_summary(
    String exifStripped,
    Object fileName,
    Object size,
  ) {
    String _temp0 = intl.Intl.selectLogic(exifStripped, {
      'true': '\' · 已剥离 EXIF\'',
      'other': '',
    });
    return '$fileName\n共 $size$_temp0';
  }

  @override
  String get backup_result_plain_warning => '导出的文件是解密后的明文，请妥善保管。';

  @override
  String backup_confirm_partial_export(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个文件',
    );
    return '确认加密导出 $_temp0？';
  }

  @override
  String get backup_set_export_password_title => '设置导出密码';

  @override
  String backup_set_export_password_desc(Object count) {
    return '将导出 $count 个文件的加密包（.cbbx）。导出密码独立于主密码：解密工具 / 恢复时凭此密码打开，**遗忘后无法找回**，请妥善保管。';
  }

  @override
  String get backup_export_password_hint => '导出密码（至少 12 位）';

  @override
  String get backup_export_password_confirm_hint => '再次输入导出密码';

  @override
  String get backup_export_password_mismatch => '两次输入的导出密码不一致';

  @override
  String get backup_start_export => '开始导出';

  @override
  String backup_status_packing(Object current, Object total) {
    return '正在加密打包 $current / $total';
  }

  @override
  String backup_status_packing_named(
    Object current,
    Object name,
    Object total,
  ) {
    return '正在加密打包 $current / $total：$name';
  }

  @override
  String get backup_status_writing => '正在写入加密包…';

  @override
  String get backup_status_saving => '正在保存到目标位置…';

  @override
  String backup_status_done_dest(Object dest, Object size) {
    return '导出完成：$dest（$size）';
  }

  @override
  String get backup_title_encrypting => '正在加密导出';

  @override
  String get backup_title_saving => '正在保存';

  @override
  String get backup_done_password_reminder => '加密包由导出密码保护；请牢记密码——遗忘后无法打开。';

  @override
  String get backup_export_encrypted => '加密导出';

  @override
  String get password_change_desc => '验证原密码后设置新密码；已加密数据不受影响（仅重新包裹根密钥）。';

  @override
  String get password_old_hint => '原密码';

  @override
  String password_new_hint(Object minLength) {
    return '新密码（至少 $minLength 位，避免常见口令和简单模式）';
  }

  @override
  String get password_confirm_new_hint => '再次输入新密码';

  @override
  String get password_change_confirm => '确认修改';

  @override
  String get password_changed_snack => '主密码已修改';

  @override
  String get password_generator_filled_notice =>
      '已生成并填入新密码与确认框（内容已隐藏）；请先复制保存，确认修改后无法再次查看。';

  @override
  String get password_generate => '生成强密码';

  @override
  String get password_regenerate => '重新生成';

  @override
  String get password_copy => '复制密码';

  @override
  String get password_strength_empty_label => '强度';

  @override
  String get password_strength_semantic_empty => '密码强度：尚未输入';

  @override
  String password_strength_semantic(Object label) {
    return '密码强度：$label';
  }

  @override
  String get password_duress_desc => '用于被胁迫时进入独立的保险箱；它不能用于找回真实数据。';

  @override
  String password_duress_update_hint(Object minLength) {
    return '输入新的胁迫密码可更新当前设置；更新会重置独立诱饵保险箱中的内容。它应与主密码明显不同，至少 $minLength 位；忘记后无法找回。';
  }

  @override
  String password_duress_create_hint(Object minLength) {
    return '请设置至少 $minLength 位、与主密码不同的胁迫密码。输入它会打开一个独立的诱饵保险箱，可正常导入自己的内容；真实索引、文件与密钥都不会打开。';
  }

  @override
  String password_duress_new_hint(Object minLength) {
    return '新的胁迫密码（至少 $minLength 位）';
  }

  @override
  String password_duress_hint(Object minLength) {
    return '胁迫密码（至少 $minLength 位）';
  }

  @override
  String get password_duress_confirm_hint => '再次输入胁迫密码';

  @override
  String get password_duress_update_btn => '更新胁迫密码';

  @override
  String get password_duress_enable_btn => '启用胁迫密码';

  @override
  String get password_duress_clear_btn => '关闭并清除胁迫密码';

  @override
  String get password_duress_required => '请输入胁迫密码';

  @override
  String get password_duress_mismatch => '两次输入的胁迫密码不一致';

  @override
  String get password_duress_updated => '胁迫密码已更新';

  @override
  String get password_duress_enabled => '胁迫密码已启用';

  @override
  String get password_duress_cleared => '胁迫密码已关闭';

  @override
  String get password_duress_clear_title => '关闭胁迫密码？';

  @override
  String get password_duress_clear_content =>
      '之后输入这个密码会作为普通错误密码处理，不再进入空的保险箱。独立的诱饵保险箱内容会一并清除；真实主密码、恢复密钥和真实数据都不会改变。';

  @override
  String get password_confirm_close => '确认关闭';

  @override
  String get password_delete_desc => '输入即全量销毁主账号数据；界面伪装为空壳诱饵，不显示销毁提示。';

  @override
  String get password_delete_risk_warning =>
      '高风险：输入删除密码会永久销毁真实保险库、独立诱饵库、应用内备份、安全日志与设置；主密码与恢复密钥都无法找回。外部导出的文件不在控制范围。\n先毁密钥材料再后台三遍覆写（随机→零→随机）；过程中界面与普通诱饵一致，不显示进度/提示；即使被强杀，下次启动也会继续。';

  @override
  String password_delete_update_hint(Object minLength) {
    return '输入新的删除密码可更新当前设置；不要与主密码、胁迫密码相同，至少 $minLength 位。';
  }

  @override
  String password_delete_create_hint(Object minLength) {
    return '请设置至少 $minLength 位、与主密码/胁迫密码不同的删除密码。忘记后无法关闭（只能继续用主密码解锁后设置新的）。';
  }

  @override
  String password_delete_new_hint(Object minLength) {
    return '新的删除密码（至少 $minLength 位）';
  }

  @override
  String password_delete_hint(Object minLength) {
    return '删除密码（至少 $minLength 位）';
  }

  @override
  String get password_delete_confirm_hint => '再次输入删除密码';

  @override
  String get password_delete_update_btn => '更新删除密码';

  @override
  String get password_delete_enable_btn => '启用删除密码';

  @override
  String get password_delete_clear_btn => '关闭删除密码（不会删除数据）';

  @override
  String get password_delete_required => '请输入删除密码';

  @override
  String get password_delete_mismatch => '两次输入的删除密码不一致';

  @override
  String get password_delete_update_confirm_title => '更新删除密码？';

  @override
  String get password_delete_enable_confirm_title => '启用删除密码？';

  @override
  String get password_delete_confirm_content =>
      '在锁屏输入删除密码会立即开始全量销毁真实主账号数据：真实保险库、独立诱饵库、应用内备份、安全日志与设置；不可恢复，也无法用主密码/恢复密钥找回。\n\n销毁先毁密钥材料再后台三遍覆写。界面会进入空壳诱饵且不显示任何销毁提示。';

  @override
  String get password_delete_confirm_save => '我明白，保存';

  @override
  String get password_delete_updated => '删除密码已更新';

  @override
  String get password_delete_enabled => '删除密码已启用';

  @override
  String get password_delete_cleared => '删除密码已关闭';

  @override
  String get password_delete_clear_title => '关闭删除密码？';

  @override
  String get password_delete_clear_content =>
      '只会移除删除密码验证器，不会删除任何数据、备份或密钥。之后输入这个密码将作为普通错误密码处理。';

  @override
  String get rename_hint => '新的文件名';

  @override
  String rename_done(Object name) {
    return '已重命名为「$name」';
  }

  @override
  String get common_select_all => '全选';

  @override
  String get common_deselect_all => '取消全选';

  @override
  String get common_exit => '退出';

  @override
  String get common_search => '搜索';

  @override
  String get common_close => '关闭';

  @override
  String get batch_add_to_album => '加入相簿';

  @override
  String get memory_card_title => '运行内存';

  @override
  String get memory_refresh_tooltip => '重新测量运行内存';

  @override
  String get memory_usage_caption => '应用当前占用';

  @override
  String memory_legend_private(Object size) {
    return '私有 $size';
  }

  @override
  String memory_legend_shared(Object size) {
    return '共享 $size';
  }

  @override
  String memory_legend_app(Object size) {
    return '应用 $size';
  }

  @override
  String import_bytes_progress(Object current, Object total) {
    return '$current / $total';
  }

  @override
  String import_bytes_progress_pct(
    Object current,
    Object percent,
    Object total,
  ) {
    return '$current / $total · $percent%';
  }

  @override
  String timeline_date(Object day, Object month) {
    return '$month月$day日';
  }

  @override
  String get backdrop_preset_classic => '经典浅色';

  @override
  String get backdrop_preset_dawn => '晨曦';

  @override
  String get backdrop_preset_ocean => '海雾';

  @override
  String get backdrop_preset_forest => '松林';

  @override
  String get backdrop_preset_dusk => '暮色';

  @override
  String get backdrop_preset_sand => '暖沙';

  @override
  String get common_save => '保存';

  @override
  String get security_fail_policy_options_summary =>
      '三档：锁定（推荐·数据不销毁）/ 锁定并销毁（旧“自毁”·不可恢复）/ 仅延迟累加（不锁不毁）';

  @override
  String get memory_detail_refresh_tooltip => '重新测量';

  @override
  String memory_cache_cleared(num count) {
    return '已清理 $count 张图片解码缓存（内存可能延后回落）';
  }

  @override
  String get memory_cache_none => '当前没有可清理的图片缓存';

  @override
  String get memory_rss_total_label => '总计 · 常驻内存（RSS）';

  @override
  String get memory_legend_hint_split =>
      '条长为常驻内存总量，按私有 / 共享拆分。私有页只属于本进程；共享页与 Flutter 引擎、系统库共用，清不掉也不该清。';

  @override
  String get memory_legend_hint_plain =>
      '本机型当前不允许读取 /proc/self/smaps_rollup 明细，因此只显示 RSS 总量，不做拆分估算。';

  @override
  String get memory_section_composition => '内存构成';

  @override
  String get memory_caption_measured => 'smaps_rollup 实测';

  @override
  String get memory_caption_unreadable => '明细不可读';

  @override
  String get memory_row_private => '私有内存';

  @override
  String get memory_note_private => '仅本进程可用的页（Private_Clean + Private_Dirty）';

  @override
  String get memory_row_shared => '共享内存';

  @override
  String get memory_note_shared =>
      '与系统及 Flutter 引擎共享的页（Shared_Clean + Shared_Dirty）';

  @override
  String get memory_row_pss => '按比例实际占用（PSS）';

  @override
  String get memory_note_pss => '共享页按共享进程数均摊，更接近系统眼里的“应用占用”';

  @override
  String get memory_row_rss => '常驻内存（RSS）';

  @override
  String get memory_note_rss => '当前系统不允许读取 /proc 明细';

  @override
  String get memory_section_process => '进程概况';

  @override
  String get memory_row_current => '当前占用';

  @override
  String get memory_note_current => 'ProcessInfo.currentRss（RSS）';

  @override
  String get memory_row_peak => '峰值占用';

  @override
  String get memory_note_peak => '进程启动至今最高（MaxRSS / VmHWM）';

  @override
  String get memory_row_headroom => '峰值余量';

  @override
  String get memory_note_headroom => '峰值与当前 RSS 的差值';

  @override
  String get memory_section_cache => '运行时缓存';

  @override
  String get memory_row_image_cache => '图片解码缓存';

  @override
  String get memory_note_cache_empty => '暂无（Flutter ImageCache 当前 0 张）';

  @override
  String memory_note_cache_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 张 · 可用下方按钮清理',
    );
    return '$_temp0';
  }

  @override
  String get memory_row_thumb_cache => '缩略图内存 LRU';

  @override
  String get memory_note_thumb_cache => '密盾加密缩略图内存缓存（上限 32 MB）；离开图库后可重新加载';

  @override
  String get memory_cache_releasing => '清理中…';

  @override
  String get memory_release_cache_btn => '释放图片缓存';

  @override
  String get memory_detail_footnote =>
      'RSS 包含 Flutter 引擎、图形库等公共映射，通常比系统设置里显示的“应用占用”偏大；PSS 把共享页按比例均摊，更接近实际占用。内存明细每 3 秒自动刷新，也可下拉重测。清理图片缓存只影响解码后的位图，不会删除缩略图密文或图库数据。';

  @override
  String get common_confirm => '确认';

  @override
  String get folder_create => '新建文件夹';

  @override
  String get folder_name_hint => '输入文件夹名称';

  @override
  String folder_create_failed(Object error) {
    return '新建文件夹失败：$error';
  }

  @override
  String get folder_rename_title => '重命名文件夹';

  @override
  String folder_rename_failed(Object error) {
    return '重命名失败：$error';
  }

  @override
  String get folder_delete_title => '删除文件夹';

  @override
  String folder_delete_message(num files, Object name, num subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: '、$subfolders 个子文件夹',
      zero: '',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: '$subfolders 个子文件夹',
      zero: '',
    );
    String _temp2 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files 个文件$_temp0',
      zero: '$_temp1',
    );
    return '文件夹「$name」内有 $_temp2，删除后其中的文件将移入回收站，可随时恢复。';
  }

  @override
  String get folder_delete_confirm => '删除';

  @override
  String folder_deleted_snack(Object name) {
    return '已删除文件夹「$name」';
  }

  @override
  String folder_delete_failed(Object error) {
    return '删除文件夹失败：$error';
  }

  @override
  String get folder_move_to => '移动到文件夹';

  @override
  String get folder_pick_parent_hint => '选择新的上级目录';

  @override
  String get folder_root => '根目录';

  @override
  String get folder_default_name => '文件夹';

  @override
  String folder_moved_snack(Object name) {
    return '已移动到「$name」';
  }

  @override
  String folder_move_failed(Object error) {
    return '移动失败：$error';
  }

  @override
  String folder_created_snack(Object name) {
    return '已创建文件夹「$name」';
  }

  @override
  String get folder_empty_title => '此文件夹为空';

  @override
  String get folder_empty_message => '可以把文件移动到这里，导入的文件也会落在当前文件夹。';

  @override
  String get folder_no_files => '此文件夹还没有文件';

  @override
  String get folder_crumb_root => '根';

  @override
  String folder_card_counts(num files, num subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files 个文件',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: ' · $subfolders 个子文件夹',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String get folder_unnamed => '未命名文件夹';

  @override
  String folder_err_not_found(Object id) {
    return '目标文件夹不存在：$id';
  }

  @override
  String get folder_err_cycle => '不能把文件夹移动到自身或它的子文件夹';

  @override
  String get audio_error_title => '音频无法播放';

  @override
  String get audio_error_detail => '文件可能已损坏或格式暂不支持';

  @override
  String audio_track_index(Object index, Object total) {
    return '$index/$total 首';
  }

  @override
  String get audio_tooltip_prev => '上一曲';

  @override
  String get audio_tooltip_next => '下一曲';

  @override
  String get archive_unsupported => '暂不支持预览，可导出后用外部工具打开';

  @override
  String get archive_corrupt => '无法打开压缩包：文件损坏或不是有效的压缩格式';

  @override
  String get archive_empty_title => '压缩包内没有文件';

  @override
  String get archive_empty_hint => '该压缩包没有任何可浏览的条目';

  @override
  String get archive_unknown_format => '无法识别的压缩格式，暂不支持预览';

  @override
  String get archive_preview_pending => '暂不可预览';

  @override
  String get archive_not_previewable => '暂不可预览，可解压后用外部工具打开';

  @override
  String get archive_locked => '保险库已锁定，请先解锁后重试';

  @override
  String get archive_text_unreadable => '无法预览该文件：内容过大或不是文本';

  @override
  String get archive_extracting_title => '正在解压到保险库…';

  @override
  String get archive_extracting_hint => '明文仅在内存中处理，完成后加密入库';

  @override
  String get archive_extract_done_title => '解压完成';

  @override
  String get archive_extract_failed_title => '解压失败';

  @override
  String archive_export_done(Object count) {
    return '已导出 $count 个文件到系统文件夹';
  }

  @override
  String archive_export_cancelled(Object count) {
    return '已取消导出（已导出 $count 个）';
  }

  @override
  String archive_extract_snack(Object count) {
    return '已解压 $count 个文件到保险库';
  }

  @override
  String archive_selected_count(Object count) {
    return '已选择 $count 个文件';
  }

  @override
  String get archive_select => '选择';

  @override
  String get archive_extract_action => '解压到保险库';

  @override
  String get archive_export_action => '导出到系统文件夹';

  @override
  String get archive_back_up_tooltip => '返回上一级';

  @override
  String get archive_image_decode_error => '无法解码该图片';

  @override
  String get archive_folder_label => '文件夹';

  @override
  String archive_bomb_entries(Object max) {
    return '压缩包条目数超过 $max 个，已拒绝打开（疑似解压炸弹）';
  }

  @override
  String archive_bomb_entry_size(Object size) {
    return '单个文件解压后超过 $size，已拒绝解压（疑似解压炸弹）';
  }

  @override
  String archive_bomb_total(Object size) {
    return '解压后总大小超过 $size，已拒绝解压（疑似解压炸弹）';
  }

  @override
  String archive_entry_missing(Object path) {
    return '压缩包内不存在该条目：$path';
  }

  @override
  String archive_extract_failed_summary(Object count, Object error) {
    return '解压失败：$error（已入库 $count 个）';
  }

  @override
  String archive_export_interrupted(Object count, Object error) {
    return '导出中断：$error（已导出 $count 个）';
  }

  @override
  String archive_extract_error(Object error) {
    return '解压失败：$error';
  }

  @override
  String archive_extract_done_summary(Object count) {
    return '已加密入库 $count 个文件';
  }

  @override
  String archive_extract_failed_list(Object count, Object details) {
    return '$count 个失败：$details';
  }

  @override
  String get office_error_corrupt => '文件已损坏，或不是有效的 Office 文档';

  @override
  String get office_error_unsupported => '暂不支持该 Office 文件类型';

  @override
  String get office_empty => '该文件不包含可显示的内容';

  @override
  String get office_sheet_empty => '该工作表没有内容';

  @override
  String office_page_indicator(Object current, Object total) {
    return '第 $current / $total 页';
  }

  @override
  String get office_prev_page => '上一页';

  @override
  String get office_next_page => '下一页';

  @override
  String office_sheet_default_name(Object index) {
    return '工作表 $index';
  }

  @override
  String get epub_error => '文件损坏或不是有效的 EPUB 文件';

  @override
  String get epub_chapter_missing => '章节内容缺失';

  @override
  String get epub_chapter_empty => '本章没有内容';

  @override
  String get epub_toc => '目录';

  @override
  String get epub_prev_chapter => '上一章';

  @override
  String get epub_next_chapter => '下一章';

  @override
  String epub_chapter_progress(Object current, Object total) {
    return '第 $current / $total 章';
  }

  @override
  String epub_chapter_fallback_title(Object number) {
    return '第 $number 章';
  }

  @override
  String get epub_start_reading => '开始阅读';

  @override
  String get epub_font_decrease => 'A-';

  @override
  String get epub_font_increase => 'A+';

  @override
  String get epub_image_placeholder => '[图片]';

  @override
  String epub_image_alt(Object alt) {
    return '[图片: $alt]';
  }

  @override
  String get markdown_empty => '暂无内容';

  @override
  String get markdown_action_source => '源码';

  @override
  String get markdown_action_render => '渲染';
}
