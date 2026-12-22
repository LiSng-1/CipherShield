// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get common_ok => 'OK';

  @override
  String get common_cancel => 'Cancel';

  @override
  String get common_done => 'Done';

  @override
  String get setup_language_label => 'Language';

  @override
  String get settings_language_section_title => 'Language';

  @override
  String get settings_language_title => 'Interface language';

  @override
  String get settings_language_description =>
      'Choose the app interface language; Follow system uses your phone language';

  @override
  String get settings_language_follow_system => 'Follow system';

  @override
  String get settings_language_zh => '简体中文';

  @override
  String get settings_language_en => 'English';

  @override
  String get album_title => 'Albums';

  @override
  String get album_create => 'New album';

  @override
  String get album_smart_section => 'Smart albums';

  @override
  String get album_my_section => 'My albums';

  @override
  String get album_longpress_hint =>
      'Long-press a card to sort / rename / delete';

  @override
  String get album_empty_title => 'No albums yet';

  @override
  String get album_empty_message =>
      'Create an album to group photos and videos; or browse the smart albums above right away.';

  @override
  String album_item_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: 'No items',
    );
    return '$_temp0';
  }

  @override
  String album_menu_summary(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return '$name · $_temp0';
  }

  @override
  String get album_rename => 'Rename';

  @override
  String get album_move_up => 'Move up';

  @override
  String get album_move_down => 'Move down';

  @override
  String get album_delete => 'Delete album';

  @override
  String get album_delete_subtitle => 'Only unlinks the album; content is kept';

  @override
  String album_created_snack(Object name) {
    return 'Album \"$name\" created';
  }

  @override
  String album_detail_title(Object name) {
    return 'Albums › $name';
  }

  @override
  String get album_manage_tooltip => 'Album actions';

  @override
  String get album_set_cover => 'Set as cover';

  @override
  String album_set_cover_done(Object name) {
    return 'Set as the cover of \"$name\"';
  }

  @override
  String get album_move_to_other => 'Move to another album…';

  @override
  String get album_remove_from_album => 'Remove from this album';

  @override
  String get album_remove_subtitle => 'Keeps the content';

  @override
  String album_removed_snack(Object name) {
    return 'Removed from \"$name\"';
  }

  @override
  String get album_pick_cover_empty => 'This album has no items yet';

  @override
  String get album_pick_cover_title => 'Pick a cover from this album';

  @override
  String get album_rename_title => 'Rename album';

  @override
  String get album_restore_auto_cover => 'Restore auto cover';

  @override
  String get album_restore_auto_cover_done => 'Auto cover restored';

  @override
  String get album_dedup_this => 'Find duplicates in this album';

  @override
  String get album_dedup_this_subtitle => 'Checks only items in this album';

  @override
  String get album_not_found_title => 'Album not found';

  @override
  String get album_not_found_message => 'The album may have been deleted.';

  @override
  String get album_empty_detail_title => 'This album is empty';

  @override
  String get album_empty_detail_message =>
      'Long-press an item on the Photos or Videos page → \"Add to album\", or add it from the viewer menu.';

  @override
  String get album_back_to_overview => 'Back to albums';

  @override
  String album_stats_line(num count, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: 'No items',
    );
    return '$_temp0 · $size';
  }

  @override
  String get album_entry_longpress_hint =>
      'Long-press an item to set as cover / remove';

  @override
  String get album_cover_badge => 'Cover';

  @override
  String album_smart_title(Object name) {
    return 'Smart album · $name';
  }

  @override
  String get album_smart_empty_title => 'No matching items';

  @override
  String get album_smart_empty_message =>
      'Smart albums filter instantly by file name or path (Last 30 days / Screenshots / Camera / Downloads); they need no index and take up no index space.';

  @override
  String get album_smart_badge =>
      'Instant filter · No index writes · Not manageable';

  @override
  String get album_name_hint => 'Album name';

  @override
  String get album_create_action => 'Create';

  @override
  String get album_add_to_title => 'Add to album';

  @override
  String album_selected_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items selected',
      one: '1 item selected',
      zero: 'Nothing selected',
    );
    return '$_temp0';
  }

  @override
  String get album_new_name_hint =>
      'Type a new album name to create and move in';

  @override
  String get album_create_and_move => 'Create and move in';

  @override
  String album_created_moved_snack(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Created \"$name\" and moved in $_temp0';
  }

  @override
  String album_moved_into_snack(Object name) {
    return 'Moved into \"$name\"';
  }

  @override
  String album_remove_from_named(Object name) {
    return 'Remove from \"$name\"';
  }

  @override
  String get album_remove_from_named_subtitle =>
      'Only removes from this album; content is kept';

  @override
  String album_removed_from_named_snack(Object name) {
    return 'Removed from \"$name\"';
  }

  @override
  String get album_move_sheet_empty =>
      'No albums yet — type a name to create the first one.';

  @override
  String get album_delete_confirm_title => 'Delete album?';

  @override
  String album_delete_confirm_message(num count, Object name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Album \"$name\" will be deleted; the $_temp0 inside will NOT be deleted — only the album link is removed.';
  }

  @override
  String get dedup_title => 'Duplicate cleanup';

  @override
  String get dedup_album_title => 'Duplicates in album';

  @override
  String get dedup_mode_exact => 'Exact duplicates';

  @override
  String get dedup_mode_similar => 'Similar images';

  @override
  String get dedup_scope_library => 'Whole library';

  @override
  String dedup_scope_album(Object name) {
    return 'Album: $name';
  }

  @override
  String get dedup_strategy_exact =>
      'Retention: exact-duplicate groups keep the item with the earliest capture/import time (ties go to the first path in lexicographic order). Bulk clear only moves items to the recycle bin, so they can be restored anytime.';

  @override
  String get dedup_strategy_similar =>
      'Retention: similar-image groups keep the highest-resolution item (ties go to the earliest time). Bulk clear only moves items to the recycle bin, so they can be restored anytime.';

  @override
  String dedup_hash_progress(Object done, Object total) {
    return 'Computing perceptual hashes $done/$total…';
  }

  @override
  String get dedup_hash_hint =>
      'The first duplicate scan of a large library must fingerprint every image; please wait.';

  @override
  String get dedup_empty_exact_title => 'No exact duplicates found';

  @override
  String get dedup_empty_similar_title => 'No similar images found';

  @override
  String get dedup_empty_exact_message =>
      'Items are grouped by file content (SHA-256); only byte-identical items appear here. There is nothing to clean up right now.';

  @override
  String get dedup_empty_similar_message =>
      'Clustered by perceptual hash (pHash, Hamming distance ≤ 12); similar images land in the same group. There is nothing to handle right now.';

  @override
  String dedup_groups_found(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count groups found',
      one: '1 group found',
      zero: '0 groups found',
    );
    return '$_temp0, items other than the keeper in each group are pre-selected by default';
  }

  @override
  String dedup_groups_selected(Object selected, Object total) {
    return '$selected of $total groups selected for bulk clear';
  }

  @override
  String get dedup_select_all_groups => 'Select all groups';

  @override
  String get dedup_clear_groups => 'Clear groups';

  @override
  String get dedup_strategy_label_exact =>
      'Exact duplicates · earliest time kept';

  @override
  String get dedup_strategy_label_similar =>
      'Similar images · highest resolution kept';

  @override
  String get dedup_bulk_confirm_title => 'Bulk-clear duplicates';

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
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return 'Move $_temp0 to the recycle bin (from $groups groups), keeping 1 per group:\n$strategy\n\nItems go to the recycle bin and can be restored there ($_temp1 retention); nothing is permanently deleted.';
  }

  @override
  String get dedup_bulk_strategy_exact =>
      '· Exact duplicates: keep the item with the earliest capture/import time; ties go to the first path in lexicographic order (the bytes are identical, so time matters most)';

  @override
  String get dedup_bulk_strategy_similar =>
      '· Similar images: keep the highest-resolution item; ties go to the earliest time';

  @override
  String get dedup_bulk_confirm_album_only =>
      'Only items within the current album are processed.';

  @override
  String get trash_move_to => 'Move to recycle bin';

  @override
  String dedup_bulk_done_snack(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Moved $_temp0 to the recycle bin';
  }

  @override
  String get trash_view => 'View recycle bin';

  @override
  String get trash_moved_toast => 'Moved to recycle bin';

  @override
  String dedup_delete_done_snack(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Moved $_temp0 to the recycle bin';
  }

  @override
  String get dedup_bulk_none => 'No duplicates to clear';

  @override
  String dedup_bulk_button(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Bulk-clear duplicates ($_temp0)';
  }

  @override
  String dedup_delete_selected_button(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Delete selected ($_temp0)';
  }

  @override
  String dedup_group_header(num count, Object group) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Group $group · $_temp0';
  }

  @override
  String dedup_group_strategy_line(num count, Object strategy) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: 'no items',
    );
    return '$strategy · removes $_temp0 in one tap';
  }

  @override
  String get dedup_keeper_badge => 'Keep';

  @override
  String get dedup_to_remove => 'Will remove';

  @override
  String get dedup_keep_this => 'Keep this one';

  @override
  String get trash_title => 'Recycle bin';

  @override
  String get trash_load_failed_title => 'Failed to read index';

  @override
  String get trash_load_failed_fallback =>
      'The index file could not be decrypted or is corrupted.';

  @override
  String get trash_load_failed_hint =>
      'The original index was protected from being overwritten. Unlock again to retry, or restore from a backup.';

  @override
  String get trash_clear => 'Clear';

  @override
  String get trash_empty_title => 'Recycle bin is empty';

  @override
  String get trash_empty_message =>
      'Items moved to the recycle bin are kept for a while, then wiped automatically on the next unlock after they expire. You can also restore or permanently delete them here.';

  @override
  String trash_stats_line(num count, num days, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: 'No items',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
      zero: '0 days',
    );
    return '$_temp0 · $size · kept $_temp1 · overwritten (3 passes)';
  }

  @override
  String get trash_purge => 'Delete forever';

  @override
  String trash_purge_message(Object name) {
    return '\"$name\" will be permanently deleted: it is first removed from the index and written to disk, then the ciphertext object and thumbnail are overwritten 3 times (random→zero→random) before deletion, and cannot be recovered.\n\nNote: under Android flash wear leveling the overwrite is best-effort, but ordinary data-recovery tools can no longer retrieve a complete file.';
  }

  @override
  String get trash_purge_confirm => 'Delete permanently';

  @override
  String get trash_biometric_purge_prompt =>
      'Confirm permanent deletion of this item?';

  @override
  String trash_purge_partial_fail(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Removed from the index, but secure overwrite failed for $_temp0. Try deleting again.';
  }

  @override
  String trash_purge_failed(Object error) {
    return 'Failed to delete forever: $error';
  }

  @override
  String get trash_clear_confirm_title => 'Clear recycle bin';

  @override
  String trash_clear_confirm_message(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Permanently delete $_temp0: they are first removed from the index and written to disk, then the ciphertext objects/thumbnails are overwritten 3 times (random→zero→random) before deletion, and cannot be recovered.';
  }

  @override
  String get trash_biometric_clear_prompt =>
      'Confirm clearing the recycle bin?';

  @override
  String trash_clear_partial_fail(num failed, num removed) {
    String _temp0 = intl.Intl.pluralLogic(
      removed,
      locale: localeName,
      other: '$removed items',
      one: '1 item',
      zero: '0 items',
    );
    String _temp1 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: '$failed items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Removed $_temp0 from the index, but secure overwrite failed for $_temp1. Try deleting again.';
  }

  @override
  String trash_clear_failed(Object error) {
    return 'Failed to clear recycle bin: $error';
  }

  @override
  String trash_item_meta(num days, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days left',
      one: '1 day left',
      zero: '0 days left',
    );
    return '$size · $_temp0';
  }

  @override
  String get trash_restore => 'Restore';

  @override
  String get storage_title => 'Storage analysis';

  @override
  String storage_kind_images(Object count) {
    return 'Photos ($count)';
  }

  @override
  String storage_kind_videos(Object count) {
    return 'Videos ($count)';
  }

  @override
  String storage_kind_files(Object count) {
    return 'Files ($count)';
  }

  @override
  String storage_active_total(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Active content, plaintext total ($_temp0)';
  }

  @override
  String storage_trash_row(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
      zero: '0 items',
    );
    return 'Recycle bin ($_temp0)';
  }

  @override
  String storage_album_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
      zero: 'No albums',
    );
    return '$_temp0';
  }

  @override
  String get storage_thumb_cache => 'Thumbnail memory cache (LRU)';

  @override
  String get storage_vault_disk =>
      'vault directory on-disk usage (ciphertext + meta)';

  @override
  String get storage_calculating => 'Calculating…';

  @override
  String get storage_note =>
      '\"Plaintext total\" counts decrypted sizes; what actually lands on disk is CBOX ciphertext objects and encrypted thumbnails.';

  @override
  String get storage_refresh => 'Refresh';

  @override
  String get disguise_title => 'Disguise shell';

  @override
  String get disguise_intro =>
      'Choose the launcher icon and name. All icons are built in and work offline; tap any app to preview first, and it only switches after you confirm. The original entry is hidden during the switch; your data and vault are unaffected.';

  @override
  String get disguise_current_label => 'Currently active';

  @override
  String get disguise_loading => 'Loading…';

  @override
  String get disguise_preview => 'Preview';

  @override
  String get disguise_search_hint => 'Search by app name or package name';

  @override
  String get disguise_search_clear => 'Clear search';

  @override
  String get disguise_default_subtitle => 'Default entry · CipherShield';

  @override
  String get disguise_builtin_subtitle => 'Built-in disguise entry';

  @override
  String get disguise_current_fallback => 'Current disguise entry';

  @override
  String disguise_switched_snack(Object name) {
    return 'Launcher icon switched to \"$name\"; the launcher entry may take a moment to refresh';
  }

  @override
  String get disguise_switch_failed => 'Switch failed (Android only)';

  @override
  String get disguise_section_builtin => 'Default & built-in entries';

  @override
  String disguise_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count entries',
      one: '1 entry',
      zero: '0 entries',
    );
    return '$_temp0';
  }

  @override
  String get disguise_section_apps => 'Built-in appearances';

  @override
  String get disguise_section_results => 'Search results';

  @override
  String disguise_search_empty(Object query) {
    return 'No apps match \"$query\"';
  }

  @override
  String get disguise_search_empty_hint =>
      'Try part of an appearance name or package name, e.g. \"Morning\" or app001';

  @override
  String get disguise_preview_title => 'Disguise preview';

  @override
  String get disguise_in_use => 'In use';

  @override
  String get disguise_confirm_note =>
      'After you confirm, the launcher icon and name will match the preview above and the original launcher entry will be hidden. The page you have open, your data, and the vault are unaffected.';

  @override
  String get disguise_confirm_current => 'Currently in use';

  @override
  String get disguise_confirm_use => 'Use this icon and name';

  @override
  String get data_err_bad_password => 'Wrong password';

  @override
  String get data_err_fail_locked =>
      'Too many failed attempts; the account is locked. Reset it with your recovery key. Your data has not been deleted.';

  @override
  String get data_err_meta =>
      'The vault metadata is corrupted or the version is not supported. Recover it with your recovery key.';

  @override
  String get data_err_hardware_missing =>
      'The hardware key on this device is missing or no longer valid, so the vault cannot be unlocked with the master password. Reset the master password with your recovery key and bind this device again (your data will not be lost).';

  @override
  String get data_err_hardware_missing_recovery =>
      'The hardware key on this device is missing or no longer valid, so the vault cannot be unlocked with the master password. Reset the master password with your recovery key and bind this device again (your data will not be lost). For now, you can sign in with your recovery key to export your data.';

  @override
  String get data_err_hardware_invalid =>
      'The hardware key on this device does not match this vault, so the vault cannot be unlocked with the master password. Reset the master password with your recovery key and bind this device again.';

  @override
  String get data_err_hardware_invalid_recovery =>
      'The hardware key on this device does not match this vault, so the vault cannot be unlocked with the master password. Reset the master password with your recovery key and bind this device again. For now, you can sign in with your recovery key to export your data.';

  @override
  String get data_err_hardware_unavailable =>
      'The hardware key service on this device is temporarily unavailable. Please try again later; if it keeps failing, reset the master password with your recovery key.';

  @override
  String get data_err_hardware_unavailable_recovery =>
      'The hardware key service on this device is temporarily unavailable. Please try again later; if it keeps failing, reset the master password with your recovery key. For now, you can sign in with your recovery key to export your data.';

  @override
  String get data_err_create_hardware =>
      'Could not create the hardware key on this device (Keystore unavailable); no vault was created. Please restart the device and try again.';

  @override
  String get data_create_vault_failed =>
      'Failed to create the vault; no data was written. Please try again.';

  @override
  String data_unlock_failed_code(Object code) {
    return 'Unlock failed ($code). Recover with your recovery key.';
  }

  @override
  String get data_duress_not_unlocked =>
      'The duress password can only be set while unlocked.';

  @override
  String data_duress_min_length(Object length) {
    return 'The duress password must be at least $length characters.';
  }

  @override
  String get data_duress_conflict =>
      'The duress password must differ from the master password and the delete password.';

  @override
  String data_set_failed_code(Object code) {
    return 'Failed to apply ($code).';
  }

  @override
  String get data_set_failed => 'Failed to apply.';

  @override
  String get data_delete_not_unlocked =>
      'The delete password can only be set while unlocked.';

  @override
  String data_delete_min_length(Object length) {
    return 'The delete password must be at least $length characters.';
  }

  @override
  String get data_delete_conflict =>
      'The delete password must differ from the master password and the duress password.';

  @override
  String get data_delete_clear_not_unlocked =>
      'The delete password can only be cleared while unlocked.';

  @override
  String data_close_failed_code(Object code) {
    return 'Failed to disable ($code).';
  }

  @override
  String get data_close_failed => 'Failed to disable.';

  @override
  String get data_duress_clear_not_unlocked =>
      'The duress password can only be cleared while unlocked.';

  @override
  String get data_recovery_key_invalid => 'Invalid recovery key.';

  @override
  String data_recovery_failed_code(Object code) {
    return 'Recovery failed ($code).';
  }

  @override
  String data_recovery_failed_meta(Object code) {
    return 'Recovery failed ($code). Please check that your backup and metadata are not corrupted.';
  }

  @override
  String get data_recovery_failed_retry => 'Recovery failed. Please try again.';

  @override
  String get data_reset_password_conflict =>
      'The new master password must differ from the duress password and the delete password.';

  @override
  String data_reset_failed_code(Object code) {
    return 'Reset failed ($code); your original data is unchanged. Please try again.';
  }

  @override
  String get data_reset_failed_write_meta =>
      'Reset failed: the vault metadata could not be written; your original data is unchanged. Please try again.';

  @override
  String get data_change_password_not_unlocked =>
      'The master password can only be changed while unlocked.';

  @override
  String get data_new_password_same_as_old =>
      'The new password is the same as the old one (rejected — choose a different password).';

  @override
  String get data_old_password_wrong => 'Wrong current password.';

  @override
  String data_change_failed_code(Object code) {
    return 'Failed to change ($code).';
  }

  @override
  String get data_change_failed => 'Failed to change.';

  @override
  String get data_export_not_unlocked =>
      'A backup can only be exported while unlocked.';

  @override
  String get data_enter_master_password => 'Please enter the master password.';

  @override
  String get data_integrity_warning =>
      'Vault metadata integrity check failed: the file may have been modified. This has been recorded in the security log.';

  @override
  String get data_enter_old_password => 'Please enter the current password.';

  @override
  String get data_enter_new_password => 'Please enter the new password.';

  @override
  String get data_password_mismatch => 'The two new passwords do not match.';

  @override
  String get data_kdf_tier_standard => 'Standard';

  @override
  String get data_kdf_tier_low => 'Low-spec';

  @override
  String data_index_load_failed(Object detail) {
    return 'Failed to read the index: $detail';
  }

  @override
  String get data_index_write_locked =>
      'The vault is not unlocked: index write refused.';

  @override
  String get data_index_write_not_loaded =>
      'The index has not finished loading: index write refused.';

  @override
  String get data_album_unnamed => 'Untitled album';

  @override
  String get data_tamper_state_invalid =>
      'Anti-tamper state verification failed (it may have been modified, corrupted, or the key was lost): environment warning counting is paused and password unlock is unaffected. Please reset anti-tamper protection in Settings.';

  @override
  String get data_tamper_state_unavailable =>
      'The anti-tamper state cannot be verified right now (the system key service is unavailable): environment warning counting is paused and password unlock is unaffected. Please restart later or reset anti-tamper protection.';

  @override
  String data_tamper_env_warn_persist_failed(Object signature) {
    return 'Environment warning ($signature): suspicious environment traits detected (e.g. root/debug/emulator). Results are advisory only and not guaranteed 100% accurate; the warning state could not be saved this time. Password unlock and your data are unaffected.';
  }

  @override
  String data_tamper_env_warn_repeat(Object signature) {
    return 'Environment warning ($signature): the same environment traits were detected on multiple cold starts (2 or more). Results are advisory only and not guaranteed 100% accurate; password unlock and your data are unaffected.';
  }

  @override
  String data_tamper_env_warn(Object signature) {
    return 'Environment warning ($signature): suspicious environment traits detected (e.g. root/debug/emulator). Results are advisory only and not guaranteed 100% accurate; password unlock and your data are unaffected.';
  }

  @override
  String get data_tamper_clear_persist_failed =>
      'Failed to update the warning state: the warning count could not be cleared this time. Password unlock and your vault data are unaffected. If it still appears after a restart, reset anti-tamper protection in Settings.';

  @override
  String get data_import_phase_preparing => 'Preparing to import';

  @override
  String get data_import_phase_reading => 'Encrypting import';

  @override
  String get data_import_phase_thumbnails => 'Generating thumbnails';

  @override
  String get data_import_phase_indexing => 'Writing vault index';

  @override
  String get data_import_manifest_empty =>
      'manifest.sha256 is empty or cannot be parsed: all files quarantined, nothing imported';

  @override
  String data_import_manifest_failed(Object error) {
    return 'Failed to read or parse manifest.sha256 ($error): all files quarantined, nothing imported';
  }

  @override
  String data_export_exif_too_large(Object mb) {
    return 'Image too large (over $mb MB) to safely strip EXIF in memory. Turn off \"Strip EXIF on export\" in Settings and try again.';
  }

  @override
  String get data_export_exif_processing =>
      'Processing image and stripping EXIF…';

  @override
  String get data_export_exif_undecodable =>
      'This JPEG image cannot be decoded; export canceled (turn off \"Strip EXIF on export\" to export it as-is).';

  @override
  String get data_export_exif_writing => 'EXIF stripped, writing…';

  @override
  String get data_export_exif_non_jpeg_warning =>
      'Only JPEG images support automatic EXIF stripping; this image is exported in its original format.';

  @override
  String data_backup_export_interrupted(Object error) {
    return 'Export failed: write to target interrupted (incomplete file cleaned up): $error';
  }

  @override
  String get data_backup_export_file_missing =>
      'Export failed: backup file does not exist (it may have been deleted)';

  @override
  String data_backup_export_picker_failed(Object error) {
    return 'Export failed: could not open the system save-location picker: $error';
  }

  @override
  String data_backup_export_open_failed(Object error) {
    return 'Export failed: could not open the export target: $error';
  }

  @override
  String get data_export_partial_empty => 'No entries selected';

  @override
  String data_export_partial_object_missing(Object fileName) {
    return 'Object missing, export canceled: $fileName';
  }

  @override
  String data_export_partial_verify_failed(Object fileName) {
    return 'Source object verification failed, export canceled: $fileName';
  }

  @override
  String data_export_partial_failed(Object error) {
    return 'Export failed: $error';
  }

  @override
  String get data_smart_album_recent30 => 'Last 30 days';

  @override
  String get data_smart_album_screenshots => 'Screenshots';

  @override
  String get data_smart_album_camera => 'Camera';

  @override
  String get data_smart_album_downloads => 'Downloads';

  @override
  String get data_capsule_all => 'All';

  @override
  String get data_capsule_favorite => 'Favorites';

  @override
  String get data_capsule_unfavorite => 'Not favorites';

  @override
  String get data_capsule_inbox => 'Inbox';

  @override
  String get data_capsule_unsorted => 'Unsorted';

  @override
  String get data_capsule_large => 'Large files';

  @override
  String get data_capsule_recent_import => 'Recently added';

  @override
  String get data_capsule_last_month => 'Last month';

  @override
  String get data_capsule_summary_all => 'Shows all entries';

  @override
  String get data_capsule_summary_favorite => 'Favorite entries only';

  @override
  String get data_capsule_summary_unfavorite => 'Entries not favorited';

  @override
  String get data_capsule_summary_inbox => 'Entries in the inbox';

  @override
  String get data_capsule_summary_unsorted =>
      'Not in the inbox and not in any album';

  @override
  String get data_capsule_summary_large =>
      'At least the large-file threshold in Settings';

  @override
  String get data_capsule_summary_recent_import =>
      'Entries imported within the last 7 days';

  @override
  String get data_capsule_summary_last_month => 'Taken last calendar month';

  @override
  String get data_capsule_summary_screenshots =>
      'Filename/path contains screenshot keywords (same as smart album)';

  @override
  String get data_capsule_summary_camera =>
      'Filename/path contains camera keywords (same as smart album)';

  @override
  String get data_capsule_summary_downloads =>
      'Filename/path contains download keywords (same as smart album)';

  @override
  String get data_capsule_summary_no_predicate => 'Same as All (no predicate)';

  @override
  String data_capsule_summary_keyword(Object keyword) {
    return 'Contains \"$keyword\"';
  }

  @override
  String data_capsule_summary_days(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Taken in the last $days days',
      one: 'Taken in the last day',
    );
    return '$_temp0';
  }

  @override
  String get data_capsule_summary_empty => 'No conditions (same as All)';

  @override
  String get data_editor_filter_original => 'Original';

  @override
  String get data_editor_filter_mono => 'Mono';

  @override
  String get data_editor_filter_warm => 'Warm';

  @override
  String get data_editor_filter_cool => 'Cool';

  @override
  String get data_editor_filter_film => 'Film';

  @override
  String get data_editor_filter_vivid => 'Vivid';

  @override
  String data_editor_image_too_large(
    Object action,
    Object height,
    Object limit,
    Object mp,
    Object width,
  ) {
    return 'Image too large ($width×$height, about $mp MP): exceeds the editor $action limit of $limit MP. Downscale the image before editing.';
  }

  @override
  String get data_editor_decode_failed => 'Cannot decode this image';

  @override
  String get data_editor_action_save => 'save';

  @override
  String get data_editor_action_preview => 'preview';

  @override
  String get home_tab_image => 'Photos';

  @override
  String get home_tab_video => 'Videos';

  @override
  String get home_tab_file => 'Files';

  @override
  String get home_tab_settings => 'Settings';

  @override
  String get home_sort_title => 'Sort';

  @override
  String get home_header_album => 'Albums';

  @override
  String get home_header_select => 'Select';

  @override
  String get home_search_images_hint => 'Search image file names or notes';

  @override
  String get home_search_videos_hint => 'Search video file names or notes';

  @override
  String get home_search_files_hint => 'Search file names or notes';

  @override
  String get home_search_clear => 'Clear search';

  @override
  String get home_search_no_match_title => 'No matching files';

  @override
  String home_search_no_match_message(Object query) {
    return 'No file has a name or note containing \"$query\".';
  }

  @override
  String home_count_size(num count, Object size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$_temp0 · $size';
  }

  @override
  String home_count_items(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$_temp0';
  }

  @override
  String get home_sort_field_label => 'Field';

  @override
  String get home_sort_direction_label => 'Direction';

  @override
  String get home_sort_field_date => 'Date';

  @override
  String get home_sort_field_name => 'Name';

  @override
  String get home_sort_field_size => 'Size';

  @override
  String get home_sort_field_type => 'Type';

  @override
  String get home_sort_desc => 'Descending';

  @override
  String get home_sort_asc => 'Ascending';

  @override
  String get home_sort_viewer_hint =>
      'The viewer\'s paging order matches the current grid sort and filter.';

  @override
  String get home_import_title => 'Import';

  @override
  String get home_import_guide =>
      'Recommended: import directly from the system gallery or file multi-select; the app encrypts each file into the vault while reading (zero storage permissions throughout). You can also copy plain files into the import directory below (via cable / file manager) and scan to import; if the directory contains manifest.sha256, every file is verified and mismatches go to quarantine.';

  @override
  String get home_import_pick_media => 'Select photos/videos (recommended)';

  @override
  String get home_import_pick_files => 'Select files (multiple allowed)';

  @override
  String get home_import_pick_saf => 'Select system folder (SAF)';

  @override
  String get home_import_scan_dir => 'Scan import directory';

  @override
  String get home_import_action => 'Import data';

  @override
  String get home_import_in_progress => 'Importing…';

  @override
  String get home_import_files_action => 'Import files';

  @override
  String get home_empty_images_title => 'No images yet';

  @override
  String get home_empty_images_message =>
      'Import from a decrypted plain-text folder, or put files into the import directory and scan to import.\nImported files are saved as encrypted CBOX objects, with the timeline and albums generated automatically.';

  @override
  String get home_empty_videos_title => 'No videos yet';

  @override
  String get home_empty_videos_message =>
      'Imported videos are also stream-decrypted during playback; no plain-text file is ever created.';

  @override
  String get home_empty_files_title => 'No files yet';

  @override
  String get home_empty_files_message =>
      'Documents other than photos/videos are grouped here; tap \"Import files\" for multi-select import, or go to the Photos page for batch photo/folder import.';

  @override
  String get home_action_multi_select => 'Multi-select';

  @override
  String get home_action_multi_select_hint =>
      'Selects this item and enters multi-select; long-press and drag to brush-select continuously';

  @override
  String get home_action_favorite => 'Favorite';

  @override
  String get home_action_unfavorite => 'Unfavorite';

  @override
  String get home_action_clear_inbox => 'Clear inbox marker';

  @override
  String get home_action_add_to_album => 'Add to album…';

  @override
  String get home_action_move_to_trash => 'Move to recycle bin';

  @override
  String home_snack_soon(Object what) {
    return '$what (coming in a later milestone)';
  }

  @override
  String get home_snack_locked => 'Vault is locked';

  @override
  String get home_snack_index_blocked =>
      'Index read failed; writes are disabled. Unlock again or restore from a backup.';

  @override
  String home_batch_failed(Object error) {
    return 'Operation failed: $error';
  }

  @override
  String home_batch_favorited(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Favorited $count items',
      one: 'Favorited 1 item',
    );
    return '$_temp0';
  }

  @override
  String home_batch_unfavorited(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Unfavorited $count items',
      one: 'Unfavorited 1 item',
    );
    return '$_temp0';
  }

  @override
  String home_batch_recycled(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items moved to recycle bin',
      one: 'Moved 1 item to recycle bin',
    );
    return '$_temp0';
  }

  @override
  String get home_undo => 'Undo';

  @override
  String home_import_failed(Object error) {
    return 'Import failed: $error';
  }

  @override
  String get home_saf_android_only =>
      'SAF folder selection is only available on Android';

  @override
  String get home_photo_picker_android_only =>
      'Photo picker is only available on Android';

  @override
  String get home_file_picker_android_only =>
      'File picker is only available on Android';

  @override
  String home_import_source_scan(Object path) {
    return 'Scan import directory · $path';
  }

  @override
  String home_import_source_saf(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return 'SAF folder ($_temp0)';
  }

  @override
  String home_import_source_photos(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return 'Photo/video picker ($_temp0)';
  }

  @override
  String home_import_source_files(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return 'File picker ($_temp0)';
  }

  @override
  String get home_import_source_files_plain => 'File picker';

  @override
  String get home_index_error_title => 'Failed to load vault index';

  @override
  String get home_index_error_message =>
      'The index file cannot be decrypted or is corrupted.';

  @override
  String get home_index_error_hint =>
      'The original index is protected from overwrite: import, delete and other write operations are disabled. Unlock again to retry, or restore from a backup.';

  @override
  String get home_timeline_today => 'Today';

  @override
  String get home_timeline_yesterday => 'Yesterday';

  @override
  String home_timeline_year(Object year) {
    return '$year';
  }

  @override
  String get home_vault_title => 'Local vault';

  @override
  String get home_vault_desc => 'AES-256-GCM · Argon2id · Local loopback only';

  @override
  String get home_vault_local_badge => 'Local';

  @override
  String get home_settings_section_title => 'Settings categories';

  @override
  String home_settings_appearance_subtitle(Object columns, Object theme) {
    return 'Theme $theme · $columns grid columns · Haptics & motion';
  }

  @override
  String home_settings_security_subtitle(Object seconds) {
    return 'Auto-lock after ${seconds}s · Screenshot protection · Master password & advanced security';
  }

  @override
  String get home_settings_playback_subtitle =>
      'Speed · PiP · Gestures & viewer';

  @override
  String get home_settings_data_subtitle =>
      'Import · Full backup · Recycle bin & duplicates';

  @override
  String get home_settings_permissions_subtitle =>
      'View permission status · Enable notifications / legacy storage manually';

  @override
  String home_settings_about_subtitle(Object version) {
    return 'Version $version';
  }

  @override
  String get home_settings_decoy_section_session => 'Session';

  @override
  String get home_settings_decoy_appearance_subtitle =>
      'Theme · Dark schedule · Grid & thumbnails · Haptics & motion';

  @override
  String get home_settings_decoy_security_subtitle =>
      'Auto-lock · Screenshot protection · Blurred previews · Proximity sensing';

  @override
  String get home_settings_decoy_playback_subtitle =>
      'Speed · PiP · Gestures · Viewer layout';

  @override
  String get home_settings_decoy_data_subtitle =>
      'Import · Storage analysis · Recycle bin & duplicates';

  @override
  String get home_settings_decoy_lock_now_subtitle =>
      'Closes this page and returns to the lock screen';

  @override
  String get home_import_result_title => 'Import result';

  @override
  String home_import_result_source(Object source) {
    return 'Source: $source';
  }

  @override
  String home_import_result_summary(
    Object failed,
    Object imported,
    Object quarantined,
  ) {
    return 'Succeeded: $imported, quarantined: $quarantined, failed: $failed';
  }

  @override
  String home_import_result_quarantined(Object files) {
    return 'Quarantined (manifest mismatch): $files';
  }

  @override
  String home_import_result_failed(Object errors) {
    return 'Failed: $errors';
  }

  @override
  String get home_import_result_ok => 'OK';

  @override
  String get home_delete_request_permission =>
      'Requesting legacy storage permission…';

  @override
  String get home_delete_waiting_consent =>
      'Waiting for system confirmation to delete originals…';

  @override
  String get home_delete_title => 'Import complete';

  @override
  String home_delete_ask(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete the $count original files on your device?',
      one: 'Delete the 1 original file on your device?',
    );
    return '$_temp0\nOnce deleted, copies outside the vault cannot be recovered.';
  }

  @override
  String get home_delete_keep => 'Keep original files';

  @override
  String home_delete_remove(Object count) {
    return 'Delete originals ($count)';
  }

  @override
  String get home_delete_consent_note =>
      'When deleting gallery media / downloads etc., the system shows a delete confirmation dialog — please allow it. Android 10 and below will first request the legacy storage permission. Read-only cloud/document sources may not be deletable.';

  @override
  String get home_delete_in_progress => 'Deleting original files';

  @override
  String home_delete_progress(Object done, Object total) {
    return '$done / $total';
  }

  @override
  String home_delete_done_all(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Deleted $count original files',
      one: 'Deleted 1 original file',
    );
    return '$_temp0';
  }

  @override
  String get home_delete_result_title => 'Original file cleanup result';

  @override
  String home_delete_summary_ok(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'All $count original files were cleaned up',
      one: 'All 1 original file was cleaned up',
    );
    return '$_temp0; the encrypted data in the vault is unaffected.';
  }

  @override
  String home_delete_summary_partial(Object deleted, Object failed) {
    return 'Deleted $deleted; failed to delete $failed.';
  }

  @override
  String home_delete_failed_list(Object files) {
    return 'Not deleted: $files';
  }

  @override
  String get home_delete_failed_more => 'etc.';

  @override
  String get home_delete_hint_legacy_denied =>
      'Legacy storage permission was not granted; the originals were kept. Enable it in Settings → Permissions and retry, or delete them manually in the system gallery / file manager.';

  @override
  String get home_delete_hint_consent_cancelled =>
      'You chose to keep the files in the system delete confirmation, so the originals were not deleted; retry later or delete them manually in the system gallery / file manager.';

  @override
  String get home_delete_hint_consent_not_started =>
      'The system delete confirmation could not be shown (unsupported by the source or system); a direct delete was attempted. Delete any remaining files manually in the system gallery / file manager.';

  @override
  String get home_delete_hint_consent_both =>
      'You chose to keep the files in the system delete confirmation (originals kept); for other sources the confirmation could not be shown — delete them manually in the system gallery / file manager.';

  @override
  String get home_delete_hint_generic =>
      'Files that could not be deleted may lack write access, or the source is read-only; delete them manually in the system gallery / file manager.';

  @override
  String home_import_progress_count(Object done, Object total) {
    return 'Completed $done / $total files';
  }

  @override
  String get home_import_reading_list => 'Reading file list…';

  @override
  String get home_import_keep_foreground =>
      'Files are encrypted into the vault one by one. Keep the app in the foreground; the result will be shown when writing completes.';

  @override
  String home_import_progress_a11y_status(
    Object done,
    Object title,
    Object total,
  ) {
    return '$title, $done / $total files completed';
  }

  @override
  String home_import_progress_a11y_current(Object name) {
    return ', current: $name';
  }

  @override
  String get security_section_title => 'Security (advanced)';

  @override
  String get security_instant_lock_title =>
      'Lock immediately when backgrounded';

  @override
  String get security_instant_lock_subtitle =>
      'When off, the timer runs in the background using the auto-lock seconds';

  @override
  String get security_unlock_delay_title => 'Unlock failure delay';

  @override
  String get security_unlock_delay_subtitle =>
      'Grows with consecutive failures, capped at 60 s; custom milliseconds allowed';

  @override
  String get security_unlock_delay_sheet_description =>
      'Wait after each wrong password = base delay × consecutive failures, up to 60 s. This is a UX-level rate limit; the real offline guessing cost comes from Argon2id.';

  @override
  String get security_unlock_delay_off => 'Off';

  @override
  String security_unlock_delay_ms(Object ms) {
    return '$ms ms';
  }

  @override
  String security_unlock_delay_seconds(Object seconds) {
    return '$seconds s';
  }

  @override
  String get security_unlock_delay_preset_off_subtitle =>
      'No extra wait (Argon2id still takes time)';

  @override
  String get security_custom_delay_title => 'Custom base delay (milliseconds)';

  @override
  String security_custom_delay_hint(Object max) {
    return 'Enter an integer from 0–$max; 0 turns it off.';
  }

  @override
  String security_custom_delay_error(Object max) {
    return 'Enter an integer from 0–$max (milliseconds)';
  }

  @override
  String get security_custom_delay_hint_example => 'e.g. 750';

  @override
  String get security_custom_delay_save => 'Save custom delay';

  @override
  String get security_fail_policy_title => 'Repeated failure handling';

  @override
  String get security_fail_policy_description =>
      'What happens after reaching the wrong-entry threshold (choose one):\n· Lock (recommended) — locks the account, data is not destroyed; the master password is no longer accepted, and a recovery key can reset unlocking immediately. Prevents someone holding your phone from deliberately entering wrong passwords to destroy your data (DoS).\n· Lock and destroy — locks the account and additionally crypto-shreds the whole vault (irreversible); this is the old \"self-destruct on repeated failures\" behavior, for only when \"data must never fall into someone else\'s hands\" outweighs everything else.\n· Delay only — neither locks nor destroys; it only increases the unlock wait with each failure, purely slowing down guessing.\nRecommended: \"Lock\" — anti-malicious-destruction (DoS) first; brute force is covered by hardware binding plus exponential backoff delays.';

  @override
  String get security_fail_policy_lock_label => 'Lock';

  @override
  String get security_fail_policy_lock_subtitle =>
      'Recommended · locks the account at the threshold, data stays intact';

  @override
  String get security_fail_policy_lock_destroy_label => 'Lock and destroy';

  @override
  String get security_fail_policy_lock_destroy_subtitle =>
      'Old \"self-destruct on repeated failures\" · crypto-shreds the whole vault, irreversible';

  @override
  String get security_fail_policy_delay_label => 'Delay only';

  @override
  String get security_fail_policy_delay_subtitle =>
      'No lock, no destroy · only grows the wait with failures';

  @override
  String get security_fail_policy_lock_summary =>
      'Recommended · locks the account at the threshold without destroying data; a recovery key can reset unlocking immediately';

  @override
  String get security_fail_policy_lock_destroy_summary =>
      'Locks and crypto-shreds the whole vault at the threshold (irreversible) · old \"self-destruct on repeated failures\" behavior';

  @override
  String get security_fail_policy_delay_summary =>
      'Neither locks nor destroys; only grows the unlock wait with each failure, purely slowing down guessing';

  @override
  String get security_fail_threshold_title => 'Action threshold';

  @override
  String security_fail_threshold_count(Object count) {
    return '$count failures';
  }

  @override
  String get security_fail_threshold_legacy_subtitle =>
      'Kept from an older version';

  @override
  String get security_fail_threshold_default_subtitle =>
      'Default · recommended';

  @override
  String get security_fail_threshold_lenient_subtitle => 'More forgiving';

  @override
  String get security_fail_threshold_description =>
      'Repeated-failure handling (lock or lock and destroy) runs after this many wrong entries; a lower threshold is safer but more likely to trigger by accident — choose carefully';

  @override
  String get security_proximity_title => 'Proximity guard';

  @override
  String get security_proximity_subtitle =>
      'Masks and pauses playback when covered or approached (takes effect after unlocking)';

  @override
  String get security_ime_switch_title => 'Auto-switch to system keyboard';

  @override
  String get security_ime_switch_subtitle =>
      'Tries to switch to the system keyboard when a password field is focused; limited on some devices and never blocks input';

  @override
  String get security_duress_title => 'Duress password';

  @override
  String get security_duress_subtitle_enabled =>
      'Enabled · under duress you enter a separate decoy vault; real data is never decrypted';

  @override
  String get security_duress_subtitle_disabled =>
      'Not enabled · you can set an emergency password to enter a separate decoy vault when coerced';

  @override
  String get security_status_enabled => 'Enabled';

  @override
  String get security_status_disabled => 'Not enabled';

  @override
  String get security_delete_password_title => 'Delete password';

  @override
  String get security_delete_password_subtitle_enabled =>
      'Enabled · entering it destroys the main account entirely; the UI becomes an empty decoy shell with no destruction notice';

  @override
  String get security_delete_password_subtitle_disabled =>
      'Not enabled · entering it when coerced destroys real data, backups and logs entirely (irreversible)';

  @override
  String get security_intrusion_log_title => 'Intrusion & security log';

  @override
  String get security_intrusion_log_subtitle =>
      'View local events such as self-destruct, environment anomalies and integrity checks';

  @override
  String get security_env_check_title => 'Environment check';

  @override
  String get security_env_check_subtitle =>
      'Manually scans for root tools/managers/system properties/active probes (read-only display)';

  @override
  String get security_reset_tamper_title => 'Reset tamper protection state';

  @override
  String get security_reset_tamper_subtitle =>
      'Rebuilds after a failed check or lost key; clears environment counters and self-destruct markers, deletes no data';

  @override
  String get security_reset_tamper_dialog_title =>
      'Reset tamper protection state?';

  @override
  String get security_reset_tamper_dialog_content =>
      'This will write a fresh trustworthy clean state: it clears environment anomaly counters and self-destruct markers.\n\nIt will not delete your vault data or change your passwords. Continue only if you trust this device and know that tamper warnings appeared before; afterwards, the environmental \"two consecutive cold starts\" counter starts over.';

  @override
  String get security_reset_tamper_confirm => 'Confirm reset';

  @override
  String get security_reset_tamper_success => 'Tamper protection state reset';

  @override
  String get security_reset_tamper_failed =>
      'Reset failed: the system keystore service or storage is temporarily unavailable, please try again later';

  @override
  String get security_disguise_shell_title => 'Disguise shell';

  @override
  String get security_disguise_shell_subtitle =>
      '10 built-in icon and name sets';

  @override
  String get security_label_master_password => 'master password';

  @override
  String get security_label_new_password => 'new password';

  @override
  String security_policy_empty(Object label) {
    return 'Enter the $label';
  }

  @override
  String security_policy_too_short(Object label, Object min) {
    return 'The $label must be at least $min characters';
  }

  @override
  String get security_policy_too_few_effective =>
      'Too few effective characters in the password; remove some spaces or separators';

  @override
  String get security_policy_all_same =>
      'The password is almost a single repeated character; use a more random combination';

  @override
  String get security_policy_dominant_character =>
      'One character dominates the password; use a more random combination';

  @override
  String get security_policy_repeated_pattern =>
      'The password repeats a short block; use a more random combination';

  @override
  String get security_policy_sequential_run =>
      'The password is an obvious ascending or descending run; pick a more random one';

  @override
  String get security_policy_keyboard_walk =>
      'The password is a common keyboard walk; pick a more random one';

  @override
  String get security_policy_short_digits_only =>
      'A short digits-only password is easy to guess; add letters or use the generator';

  @override
  String get security_policy_common_password =>
      'The password is too common (including simple variants); pick another or use the generator';

  @override
  String get security_strength_rejected => 'Does not meet requirements';

  @override
  String get security_strength_weak => 'Weak';

  @override
  String get security_strength_fair => 'Fair';

  @override
  String get security_strength_strong => 'Strong';

  @override
  String get security_score_section_device => 'Device security';

  @override
  String get security_score_section_app => 'App protection';

  @override
  String get security_score_section_file => 'File security';

  @override
  String get security_score_grade_excellent => 'Secure';

  @override
  String get security_score_grade_good => 'Good';

  @override
  String get security_score_grade_attention => 'Needs attention';

  @override
  String get security_score_grade_risk => 'At risk';

  @override
  String get security_score_unreadable => 'System interface unavailable';

  @override
  String get security_score_vault_dir_unreadable =>
      'Cannot read the vault directory';

  @override
  String get security_score_item_lock_title => 'Secure screen lock';

  @override
  String get security_score_item_lock_ok =>
      'PIN / pattern / password / biometrics screen lock set';

  @override
  String get security_score_item_lock_bad =>
      'No secure screen lock; a lost device can be opened directly';

  @override
  String get security_score_item_lock_suggestion =>
      'Set a secure screen lock (PIN / pattern / password / biometrics)';

  @override
  String get security_score_item_encryption_title => 'Storage encryption';

  @override
  String get security_score_item_encryption_ok =>
      'System reports storage encrypted (FBE/FDE)';

  @override
  String get security_score_item_encryption_bad =>
      'System does not report storage as encrypted';

  @override
  String get security_score_item_encryption_suggestion =>
      'Make sure system storage encryption is enabled';

  @override
  String get security_score_item_adb_title => 'USB debugging';

  @override
  String get security_score_item_adb_ok => 'ADB debugging is off';

  @override
  String get security_score_item_adb_bad =>
      'ADB debugging is on; a connected computer gains elevated access';

  @override
  String get security_score_item_adb_suggestion =>
      'Turn off USB debugging in developer options when not debugging';

  @override
  String get security_score_item_dev_options_title => 'Developer options';

  @override
  String get security_score_item_dev_options_ok => 'Developer options are off';

  @override
  String get security_score_item_dev_options_bad =>
      'Developer options are on (2 points kept)';

  @override
  String get security_score_item_dev_options_suggestion =>
      'Turn off developer options for everyday use';

  @override
  String get security_score_item_root_title => 'Root detection';

  @override
  String get security_score_item_root_ok =>
      'No su path or test-keys signs found (best-effort)';

  @override
  String get security_score_item_root_bad =>
      'Root signs detected (su files or test-keys); the app does not block usage, but risk is higher';

  @override
  String get security_score_item_root_suggestion =>
      'On a rooted device, confirm it is trustworthy and note that Keystore may be bypassed';

  @override
  String get security_score_item_screenshot_title => 'Screenshot protection';

  @override
  String get security_score_item_screenshot_ok =>
      'On: FLAG_SECURE / sensitive-screen masking active';

  @override
  String get security_score_item_screenshot_bad =>
      'Off: recents/screenshots may expose content';

  @override
  String get security_score_item_screenshot_suggestion =>
      'Turn on \"Screenshot protection\"';

  @override
  String get security_score_item_proximity_ok =>
      'On: content is hidden when covered';

  @override
  String get security_score_item_proximity_bad =>
      'Off: nothing auto-hides when someone approaches';

  @override
  String get security_score_item_proximity_suggestion =>
      'Turn on \"Proximity guard\"';

  @override
  String get security_score_item_auto_lock_title => 'Auto-lock time';

  @override
  String security_score_item_auto_lock_detail(Object seconds) {
    return 'Auto-lock after $seconds s';
  }

  @override
  String security_score_item_auto_lock_detail_long(Object seconds) {
    return 'Auto-lock after $seconds s (long)';
  }

  @override
  String get security_score_item_auto_lock_suggestion =>
      'Set auto-lock to 30 s or less (15 s recommended)';

  @override
  String get security_score_item_instant_lock_ok =>
      'On: leaving the app requires unlocking immediately';

  @override
  String get security_score_item_instant_lock_bad =>
      'Off: waits for the auto-lock timer';

  @override
  String get security_score_item_instant_lock_suggestion =>
      'Turn on \"Lock immediately when backgrounded\"';

  @override
  String get security_score_item_blur_title => 'Blur previews';

  @override
  String get security_score_item_blur_ok =>
      'On: thumbnails / viewer / notification shade are blurred';

  @override
  String get security_score_item_blur_bad =>
      'Off: thumbnails are readable directly';

  @override
  String get security_score_item_blur_suggestion => 'Turn on \"Blur previews\"';

  @override
  String get security_score_item_ime_ok =>
      'On: prefers the system keyboard for password input (best-effort)';

  @override
  String get security_score_item_ime_bad =>
      'Off: a third-party keyboard could log your password';

  @override
  String get security_score_item_ime_suggestion =>
      'Turn on \"Auto-switch to system keyboard\"';

  @override
  String get security_score_item_exif_title => 'Strip EXIF on export';

  @override
  String get security_score_item_exif_ok =>
      'On: EXIF/location removed from decodable JPEG exports';

  @override
  String get security_score_item_exif_bad =>
      'Off: exported images may keep the capture location';

  @override
  String get security_score_item_exif_suggestion =>
      'Turn on \"Strip EXIF on export\"';

  @override
  String get security_score_item_duress_ok =>
      'Set: the duress password opens a separate decoy vault';

  @override
  String get security_score_item_duress_bad =>
      'Not set: no decoy entry when coerced';

  @override
  String get security_score_item_duress_suggestion =>
      'If your scenario needs it, set a duress password (creates a separate decoy vault)';

  @override
  String get security_score_item_structure_title =>
      'Cipher objects & thumbnails complete';

  @override
  String security_score_structure_detail_ok(
    Object objectCount,
    Object thumbCount,
  ) {
    return '$objectCount objects / $thumbCount thumbnails, 0 missing, 0 non-cipher';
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
      other: ', $orphan orphaned cipher files',
      zero: '',
    );
    return '$missing missing, $nonCipher non-cipher files$_temp0';
  }

  @override
  String get security_score_structure_suggestion =>
      'Re-import missing entries or run the integrity check; confirm objects/thumbs only contain .cbox ciphertext';

  @override
  String get security_score_item_meta_index_title => 'Metadata & index';

  @override
  String security_score_meta_index_detail(Object index, Object meta) {
    return 'vault.meta $meta · index.enc $index';
  }

  @override
  String get security_status_present => 'present';

  @override
  String get security_status_missing => 'missing';

  @override
  String get security_status_loaded => 'present and loaded';

  @override
  String get security_status_not_loaded => 'missing / not loaded';

  @override
  String get security_score_meta_index_suggestion =>
      'Check vault metadata and index; restore from backup if needed';

  @override
  String get security_score_item_plaintext_title => 'No plaintext leftovers';

  @override
  String get security_score_plaintext_detail_ok =>
      'Objects/thumbnails all .cbox; no image/video/document plaintext extensions found';

  @override
  String security_score_plaintext_detail_bad(
    Object nonCipherCount,
    Object plaintextCount,
  ) {
    return '$plaintextCount plaintext extensions found, $nonCipherCount non-cipher files';
  }

  @override
  String get security_score_plaintext_suggestion =>
      'Remove plaintext/non-.cbox files from the vault directory; never put decrypted content back into vault manually';

  @override
  String get security_score_item_temp_title => 'No temp file leftovers';

  @override
  String get security_score_temp_detail_ok => 'No .tmp / .part leftovers found';

  @override
  String security_score_temp_detail_bad(Object count) {
    return '$count .tmp / .part leftovers found';
  }

  @override
  String get security_score_temp_suggestion =>
      'After confirming no import/export is running, clean up the temp leftovers';

  @override
  String get security_score_item_backup_title => 'Backup recency';

  @override
  String get security_score_backup_none => 'No full-vault backup created yet';

  @override
  String security_score_backup_detail(Object days) {
    return 'Last backup $days days ago';
  }

  @override
  String security_score_backup_detail_long(Object days) {
    return 'Last backup $days days ago (old)';
  }

  @override
  String get security_score_backup_suggestion =>
      'Create a new full-vault backup in \"Data & backup\"';

  @override
  String get security_tamper_dismiss_tooltip => 'Dismiss warning';

  @override
  String get security_env_check_running => 'Checking…';

  @override
  String get security_env_check_start => 'Start check';

  @override
  String get security_env_check_retry => 'Check again';

  @override
  String get security_env_check_disclaimer =>
      'Note: this check is read-only and performs no cleanup or blocking, and it does not affect unlocking or data. Results are informational only, not guaranteed 100% accurate — hidden root (Magisk DenyList/Zygisk, renamed or hidden mounts, etc.) may evade detection; \"not found\" does not prove the device is unrooted.';

  @override
  String get security_env_group_root => 'Root traces (files/directories)';

  @override
  String get security_env_group_manager => 'Root managers / related apps';

  @override
  String get security_env_group_system => 'System signatures & properties';

  @override
  String get security_env_group_probe => 'Active probes';

  @override
  String get security_env_group_other => 'Other';

  @override
  String security_env_hit_count(Object hit, Object total) {
    return '$hit / $total hit';
  }

  @override
  String get security_env_hit => 'Hit';

  @override
  String get security_env_miss => 'Not detected';

  @override
  String get security_env_checking => 'Checking device environment…';

  @override
  String security_env_summary_suspicious(Object count) {
    return '$count root/risk signs found';
  }

  @override
  String get security_env_summary_unknown =>
      'Device environment cannot be confirmed right now';

  @override
  String get security_env_summary_clean => 'No root signs found';

  @override
  String get security_env_summary_suspicious_detail =>
      'These signs are common on rooted / flashed / debug devices. Root weakens on-device protection (offline guessing, keylogging, memory capture after unlocking); confirm the device source is trustworthy.';

  @override
  String get security_env_channel_unavailable => 'channel unavailable';

  @override
  String security_env_summary_error_detail(Object error) {
    return 'The check could not run ($error); this does not mean the device is safe.';
  }

  @override
  String get security_env_summary_clean_detail =>
      'This check found no common root signs. Results are informational only, not guaranteed 100% accurate and may miss cases.';

  @override
  String get permission_page_title => 'Permissions';

  @override
  String get permission_refresh_tooltip => 'Refresh permission status';

  @override
  String get permission_intro =>
      'This page lists the system capabilities the app uses, plus the system entries behind Xiaomi\'s \"Other permissions\". The system prompt only appears when you tap \"Enable\"; special permissions are managed on the system permission page. Denying a permission never affects vault unlocking or local encryption.';

  @override
  String get permission_section_system => 'System permission management';

  @override
  String get permission_section_system_caption =>
      'Opens Xiaomi\'s \"Other permissions\" from here';

  @override
  String get permission_system_all_title =>
      'App permission management (system)';

  @override
  String get permission_system_all_subtitle =>
      'Opens Xiaomi\'s \"Other permissions\" / system app permission page: clipboard, device motion & orientation, app list, media volume control, home-screen shortcuts, lock screen display, background pop-ups, live wallpaper service, chained launch management, and more.';

  @override
  String get permission_status_system_managed => 'System-managed';

  @override
  String get permission_action_open => 'Open';

  @override
  String get permission_system_app_details_title =>
      'App info / battery & background';

  @override
  String get permission_system_app_details_subtitle =>
      'Autostart, power-saving policy and background restrictions are managed on the system \"App info\" page.';

  @override
  String get permission_status_system => 'System';

  @override
  String get permission_section_requestable => 'Permissions we can request';

  @override
  String get permission_notifications_title => 'Notifications';

  @override
  String get permission_notifications_subtitle_runtime =>
      'Used for the notification bar / lock-screen media controls and progress during video playback. Playback still works locally without it.';

  @override
  String get permission_notifications_subtitle_none =>
      'This system has no runtime notification permission; if notifications were turned off, re-allow them in system settings.';

  @override
  String get permission_status_granted => 'Granted';

  @override
  String get permission_status_denied => 'Not granted';

  @override
  String get permission_action_open_notification_settings =>
      'Open notification settings';

  @override
  String get permission_action_open_app_settings => 'Open app settings';

  @override
  String get permission_action_go_enable => 'Enable';

  @override
  String get permission_legacy_storage_title => 'Legacy storage access';

  @override
  String get permission_legacy_storage_subtitle =>
      'On Android 10 and below, used to delete imported originals and access legacy directories. Android 11+ uses the system picker instead and needs no such permission.';

  @override
  String get permission_section_on_demand =>
      'One-time grants (no permanent permission)';

  @override
  String get permission_info_album_title => 'Photo / video import';

  @override
  String get permission_info_album_subtitle =>
      'The system photo picker only reads the items you pick this time; it never grants access to your whole media library.';

  @override
  String get permission_info_files_title => 'File / folder import';

  @override
  String get permission_info_files_subtitle =>
      'The system file picker grants read access per use; deleting originals additionally needs write access from the source or a system delete confirmation.';

  @override
  String get permission_info_delete_title => 'Deleting originals';

  @override
  String get permission_info_delete_subtitle =>
      'On Android 11+ the system shows a delete confirmation; cancelling or a read-only source keeps the original file and says so clearly.';

  @override
  String get permission_info_biometric_title => 'Biometric confirmation';

  @override
  String get permission_info_biometric_subtitle =>
      'Only used as a second confirmation for already-unlocked actions such as export and permanent delete, never as a password-free unlock.';

  @override
  String get permission_section_miui =>
      'Xiaomi \"Other permissions\", item by item';

  @override
  String get permission_section_miui_caption =>
      'Tap any item to open the system permission page';

  @override
  String get permission_clipboard_title => 'Clipboard (read / write)';

  @override
  String get permission_clipboard_subtitle =>
      'Copying passwords and text uses the system clipboard; the toggle lives on the system permission page';

  @override
  String get permission_motion_title => 'Device motion & orientation';

  @override
  String get permission_motion_subtitle =>
      'The proximity guard reads the distance sensor; the toggle lives on the system permission page';

  @override
  String get permission_app_list_title => 'Read app list';

  @override
  String get permission_app_list_subtitle =>
      'Disguise shell uses original built-in artwork; view or manage it on the system page';

  @override
  String get permission_media_volume_title => 'Media volume control';

  @override
  String get permission_media_volume_subtitle =>
      'Video gestures adjust media volume (MODIFY_AUDIO_SETTINGS, granted at install)';

  @override
  String get permission_shortcut_title => 'Home-screen shortcuts';

  @override
  String get permission_shortcut_subtitle =>
      'This app does not create home-screen shortcuts; view it on the system permission page';

  @override
  String get permission_lock_screen_title => 'Lock screen display';

  @override
  String get permission_lock_screen_subtitle =>
      'Media playback notifications / lock-screen media controls are managed by the system permission center';

  @override
  String get permission_background_popup_title => 'Background pop-ups';

  @override
  String get permission_background_popup_subtitle =>
      'This app does not request background pop-ups; PiP uses the system picture-in-picture feature';

  @override
  String get permission_wallpaper_title => 'Live wallpaper service';

  @override
  String get permission_wallpaper_subtitle =>
      'This app does not provide a live wallpaper service';

  @override
  String get permission_chain_launch_title => 'Chained launch management';

  @override
  String get permission_chain_launch_subtitle =>
      'This app does not request associated/chained launch; view it on the system permission page';

  @override
  String get permission_sms_nfc_title => 'SMS / MMS / nearby devices';

  @override
  String get permission_sms_nfc_subtitle =>
      'This app does not request SMS, MMS or nearby devices permissions';

  @override
  String get permission_status_not_requested => 'Not requested';

  @override
  String get permission_section_restrained =>
      'Sensitive permissions we never request';

  @override
  String get permission_restrained_title => 'Deliberate restraint';

  @override
  String get permission_restrained_subtitle =>
      'We do not request overlay, background pop-ups, accessibility, device admin, contacts, location, camera or microphone permissions.';

  @override
  String get permission_action_open_system_notification_settings =>
      'Open system notification settings';

  @override
  String permission_footer_sdk(Object sdk) {
    return 'Current Android API $sdk. Permission status changes with system settings and refreshes automatically when you return to this page.';
  }

  @override
  String get permission_footer_unsupported =>
      'This environment cannot query system permission status (desktop/test hosts degrade automatically).';

  @override
  String get permission_action_requesting => 'Requesting…';

  @override
  String get settings_off => 'Off';

  @override
  String get settings_default => 'Default';

  @override
  String get settings_appearance_title => 'Appearance';

  @override
  String get settings_theme_section_title => 'Theme';

  @override
  String get settings_theme_mode_title => 'Theme mode';

  @override
  String get settings_theme_mode_description =>
      'Choose the interface look; Follow system tracks the system dark mode';

  @override
  String get settings_theme_light => 'Light';

  @override
  String get settings_theme_light_subtitle => 'White background by default';

  @override
  String get settings_theme_dark => 'Dark';

  @override
  String get settings_theme_dark_subtitle => 'Black background by default';

  @override
  String get settings_theme_follow_system => 'Follow system';

  @override
  String get settings_theme_follow_system_subtitle =>
      'Follows the system dark mode';

  @override
  String get settings_dark_schedule_title => 'Dark schedule';

  @override
  String get settings_dark_schedule_on_subtitle =>
      'Switches to dark at the set time, can cross midnight';

  @override
  String get settings_dark_schedule_off_subtitle => 'Off (follows theme mode)';

  @override
  String get settings_dark_schedule_from_title => 'Dark start time';

  @override
  String get settings_dark_schedule_from_description =>
      'Enters dark mode at the set time (can cross midnight)';

  @override
  String get settings_dark_schedule_to_title => 'Dark end time';

  @override
  String get settings_dark_schedule_to_description =>
      'Switches back to Light or Follow system at the set time';

  @override
  String get settings_interface_section_title => 'Interface';

  @override
  String get settings_glass_title => 'Liquid glass';

  @override
  String get settings_glass_description =>
      'Full mode has richer highlights and refractions but uses more GPU; Lite keeps the glass capsules and springs and feels smoother';

  @override
  String get settings_glass_full => 'Full';

  @override
  String get settings_glass_full_subtitle =>
      'Richer highlights and refractions; looks best on high-refresh-rate displays';

  @override
  String get settings_glass_lite => 'Lite';

  @override
  String get settings_glass_lite_subtitle => 'Recommended · smoothness first';

  @override
  String get settings_grid_columns_title => 'Grid columns';

  @override
  String get settings_grid_columns_description =>
      'You can also pinch on the grid for a quick adjustment';

  @override
  String settings_grid_columns_value(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count columns',
      one: '1 column',
    );
    return '$_temp0';
  }

  @override
  String get settings_grid_corner_title => 'Grid corner radius';

  @override
  String get settings_grid_corner_description =>
      'Corner radius of image and video thumbnail cards';

  @override
  String get settings_grid_corner_option_square_subtitle => 'Squarer';

  @override
  String get settings_grid_corner_option_default_subtitle =>
      'Default (recommended)';

  @override
  String get settings_grid_corner_option_round_subtitle => 'More rounded';

  @override
  String get settings_grid_spacing_title => 'Grid spacing';

  @override
  String get settings_grid_spacing_description =>
      'Whitespace between adjacent thumbnails';

  @override
  String get settings_grid_spacing_option_compact_subtitle => 'More compact';

  @override
  String get settings_grid_spacing_option_spacious_subtitle => 'More spacious';

  @override
  String get settings_thumb_quality_title => 'Thumbnail quality';

  @override
  String get settings_thumb_quality_description =>
      'Applies to thumbnails of images and videos imported from now on';

  @override
  String get settings_thumb_quality_option_memory_subtitle =>
      'Uses less memory';

  @override
  String get settings_thumb_quality_option_balanced_subtitle =>
      'Balanced (recommended)';

  @override
  String get settings_thumb_quality_option_sharp_subtitle =>
      'Sharper, uses more memory';

  @override
  String get settings_timeline_grouped_title => 'Timeline grouping';

  @override
  String get settings_timeline_grouped_subtitle => 'Grouped by year → day';

  @override
  String get settings_haptic_title => 'Haptic feedback';

  @override
  String get settings_haptic_subtitle =>
      'Haptic feedback for selection, multi-select, and similar actions';

  @override
  String get settings_haptic_strength_title => 'Haptic strength';

  @override
  String get settings_haptic_light => 'Light';

  @override
  String get settings_haptic_medium => 'Medium';

  @override
  String get settings_haptic_heavy => 'Strong';

  @override
  String get settings_reduce_motion_title => 'Reduce motion';

  @override
  String get settings_reduce_motion_subtitle =>
      'Removes movement, scaling, and springs; tab and page transitions keep only a fade (about 100–300 ms)';

  @override
  String get settings_page_transition_title => 'Page transition';

  @override
  String get settings_page_transition_subtitle =>
      'Transition style for bottom tab switches and page push/pop; becomes a plain fade when Reduce motion is on';

  @override
  String get settings_page_transition_description =>
      'Transition style for bottom tab switches and page push/pop';

  @override
  String get settings_page_transition_fade => 'Fade';

  @override
  String get settings_page_transition_fade_subtitle =>
      'Old page fades out as the new one fades in (recommended)';

  @override
  String get settings_page_transition_slide => 'Slide';

  @override
  String get settings_page_transition_slide_subtitle =>
      'New page slides in from the right as the old one exits left';

  @override
  String get settings_page_transition_zoom => 'Zoom fade';

  @override
  String get settings_page_transition_zoom_subtitle =>
      'New page scales up slightly and fades in';

  @override
  String get settings_album_section_title => 'Album categories';

  @override
  String get settings_capsule_manager_title => 'Category capsule manager';

  @override
  String get settings_capsule_manager_subtitle =>
      'Show or hide presets · reorder · create custom filter capsules';

  @override
  String get settings_security_title => 'Security';

  @override
  String get settings_auto_lock_title => 'Auto lock';

  @override
  String get settings_auto_lock_description =>
      'Locks automatically after this time in the background; import/export, PiP, or background playback delays the lock';

  @override
  String settings_seconds_value(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds seconds',
      one: '1 second',
    );
    return '$_temp0';
  }

  @override
  String settings_minutes_value(num minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes minutes',
      one: '1 minute',
    );
    return '$_temp0';
  }

  @override
  String get settings_screenshot_protection_title => 'Screenshot protection';

  @override
  String get settings_screenshot_protection_subtitle =>
      'Blocks screenshots and recent-apps previews; unlock and password screens are always protected';

  @override
  String get settings_preview_veil_title => 'Preview masking';

  @override
  String get settings_preview_veil_description =>
      'Masks thumbnails against shoulder surfing; screenshot protection (FLAG_SECURE) handles capture leaks';

  @override
  String get settings_preview_veil_off_subtitle => 'Thumbnails shown as-is';

  @override
  String get settings_preview_veil_mosaic => 'Mosaic';

  @override
  String get settings_preview_veil_mosaic_option => 'Mosaic (recommended)';

  @override
  String get settings_preview_veil_mosaic_subtitle =>
      'Hard-edged pixel blocks with almost zero GPU cost';

  @override
  String get settings_preview_veil_mosaic_soft => 'Soft-edge mosaic';

  @override
  String get settings_preview_veil_mosaic_soft_subtitle =>
      'Soft pixel blocks with zero GPU cost';

  @override
  String get settings_preview_veil_block => 'Color blocks';

  @override
  String get settings_preview_veil_block_subtitle =>
      'Solid color blocks; stronger masking and cheaper decoding';

  @override
  String get settings_preview_veil_smear => 'Smear';

  @override
  String get settings_preview_veil_smear_subtitle =>
      'Flowing smear; processed once with no ongoing cost';

  @override
  String get settings_preview_veil_oil => 'Oil painting';

  @override
  String get settings_preview_veil_oil_subtitle =>
      'Oil-painting blocks; processed once with no ongoing cost';

  @override
  String get settings_preview_veil_halftone => 'Halftone';

  @override
  String get settings_preview_veil_halftone_subtitle =>
      'Color halftone dots; processed once with no ongoing cost';

  @override
  String get settings_preview_veil_blur => 'Gaussian blur';

  @override
  String get settings_preview_veil_blur_subtitle =>
      'Softer fine-grain blur, slightly more expensive';

  @override
  String get settings_strip_exif_title => 'Strip EXIF on export';

  @override
  String get settings_strip_exif_subtitle =>
      'Re-encodes decodable JPEGs up to 64 MB to strip EXIF and location data; other formats export as-is';

  @override
  String get settings_change_password_title => 'Change master password';

  @override
  String get settings_change_password_subtitle =>
      'Verify the old password, then set a new one';

  @override
  String get settings_lock_now_title => 'Lock now';

  @override
  String get settings_lock_now_subtitle =>
      'Ends the session and clears keys from memory';

  @override
  String get settings_playback_page_title => 'Playback & viewer';

  @override
  String get settings_playback_section_title => 'Playback';

  @override
  String get settings_default_speed_title => 'Default speed';

  @override
  String get settings_default_speed_description =>
      'Initial playback speed when a video is first opened';

  @override
  String get settings_long_press_speed_title => 'Long-press speed';

  @override
  String get settings_long_press_speed_description =>
      'Temporary speed while long-pressing the video; releasing restores it';

  @override
  String get settings_long_press_speed_default_label => 'Default (3.0x)';

  @override
  String get settings_long_press_speed_default_value => '3.0x (default)';

  @override
  String get settings_intro_skip_title => 'Skip intro';

  @override
  String get settings_intro_skip_description =>
      'When a video opens without a valid resume point, playback starts from this second';

  @override
  String get settings_end_skip_title => 'Skip outro';

  @override
  String get settings_end_skip_description =>
      'Jumps to the next episode near the end (requires Auto play next; single-episode loop takes priority)';

  @override
  String get settings_auto_play_next_title => 'Auto play next';

  @override
  String get settings_remember_position_title => 'Remember position';

  @override
  String get settings_seek_step_title => 'Seek step';

  @override
  String get settings_seek_step_subtitle =>
      'Step used when double-tapping the video or using the seek bar; the PiP button follows it';

  @override
  String get settings_background_play_title => 'Background playback';

  @override
  String get settings_background_play_subtitle =>
      'PiP always continues; when on, playback also continues in the background (mixed with other apps, no focus stealing)';

  @override
  String get settings_pip_title => 'Picture-in-picture window';

  @override
  String get settings_pip_subtitle =>
      'Pressing Home during playback opens the mini window (PIP)';

  @override
  String get settings_mute_start_title => 'Start muted';

  @override
  String get settings_mute_start_subtitle =>
      'Every newly opened video starts muted; turn the sound back on in the player';

  @override
  String get settings_remember_brightness_title => 'Remember brightness';

  @override
  String get settings_remember_brightness_subtitle =>
      'Restores the previous player-window brightness when opening a video; when off, it is not restored';

  @override
  String get settings_loudness_boost_title => 'Loudness boost';

  @override
  String get settings_loudness_boost_subtitle =>
      'Boosts media output gain through the system LoudnessEnhancer; some devices or players may not support it';

  @override
  String get settings_loudness_boost_description =>
      'Boosts media output gain through the system LoudnessEnhancer; some devices or players may not support it, so judge by what you hear';

  @override
  String get settings_viewer_section_title => 'Viewer';

  @override
  String get settings_viewer_dim_title => 'Viewer dim level';

  @override
  String get settings_viewer_dim_description =>
      'Dim level of the background outside the image; lower values let more of the interface show through';

  @override
  String get settings_viewer_dim_option_full_subtitle =>
      'Hides the interface behind';

  @override
  String get settings_viewer_dim_option_more_subtitle =>
      'Shows more of the background';

  @override
  String get settings_gesture_hints_title => 'Viewer gesture hints';

  @override
  String get settings_gesture_hints_subtitle =>
      'Briefly shows gesture tips when the viewer opens';

  @override
  String get settings_film_strip_title => 'Bottom film strip';

  @override
  String get settings_film_strip_subtitle =>
      'Shows a scrollable thumbnail strip at the bottom of the image viewer';

  @override
  String get settings_double_tap_zoom_title => 'Double-tap zoom';

  @override
  String get settings_double_tap_zoom_description =>
      'Zoom level applied when double-tapping in the image viewer';

  @override
  String get settings_data_title => 'Data & backup';

  @override
  String get settings_data_title_decoy => 'Data';

  @override
  String get settings_import_ask_delete_title =>
      'Ask to delete originals after import';

  @override
  String get settings_import_ask_delete_subtitle =>
      'After a successful import, offers Keep or Delete; deletion shows progress, and failures or quarantined files are kept';

  @override
  String get settings_large_file_threshold_title =>
      'Large-file filter threshold';

  @override
  String get settings_large_file_threshold_subtitle =>
      'Size threshold used by the large-file filter capsule';

  @override
  String get settings_full_backup_title => 'Full vault backup (CBBX)';

  @override
  String get settings_full_backup_subtitle =>
      'Create a full backup or restore from one';

  @override
  String get settings_storage_analysis_subtitle =>
      'Usage by category, recycle bin, and ciphertext on disk';

  @override
  String get settings_recycle_retention_title => 'Recycle bin retention';

  @override
  String get settings_recycle_retention_subtitle =>
      'Expired items are deleted permanently on the next unlock or retention change';

  @override
  String get settings_recycle_retention_description =>
      'Expired items are deleted permanently and cannot be recovered; shortening the retention immediately cleans up overdue items';

  @override
  String get settings_recycle_retention_option_faster_subtitle =>
      'Frees space sooner';

  @override
  String settings_days_value(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String settings_recycle_subtitle(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return 'Auto-cleaned when expired · kept for $_temp0';
  }

  @override
  String get settings_dedup_clean_subtitle =>
      'Exact duplicates / similar images';

  @override
  String get settings_about_title => 'About';

  @override
  String get settings_about_version_title => 'Version';

  @override
  String get settings_about_app_name => 'CipherShield';

  @override
  String get settings_about_license_title => 'Open-source licenses';

  @override
  String get settings_about_license_subtitle =>
      'Third-party component licenses such as SecLists (MIT)';

  @override
  String get settings_about_legalese => 'Local encrypted vault';

  @override
  String get settings_about_guide_title => 'Encryption · interactive guide';

  @override
  String get settings_about_guide_summary =>
      'Understand it in 5 steps: master password → Argon2id → VMK → per-object DEK → ciphertext/destruction';

  @override
  String get settings_about_step_master_password => 'Master password';

  @override
  String get settings_about_step_ciphertext => 'Ciphertext';

  @override
  String get settings_about_guide_hint =>
      'Tap to open the interactive page: switch through 5 steps to see the key chain, algorithms, and security boundaries of each step.';

  @override
  String setup_step_indicator(Object step) {
    return 'Step $step of 3';
  }

  @override
  String get setup_next_button => 'Next';

  @override
  String get setup_finish_button => 'Create vault';

  @override
  String get setup_title => 'Set master password';

  @override
  String get setup_password_intro =>
      'Your master password is the only root of decryption. If you forget it, the data cannot be recovered except through the recovery key.';

  @override
  String setup_password_hint(Object min) {
    return 'Master password (at least $min characters; avoid common phrases and simple patterns)';
  }

  @override
  String get setup_confirm_password_hint => 'Re-enter master password';

  @override
  String get setup_mismatch_error => 'The two master passwords do not match';

  @override
  String setup_generator_filled_notice(Object length) {
    return 'Generated and filled a $length-character random password (hidden). Copy and save it now — you cannot view it again after leaving.';
  }

  @override
  String get setup_generator_failed_notice =>
      'Generation failed. Try again or enter a strong password manually';

  @override
  String get setup_copy_done_notice =>
      'Copied to clipboard. Other apps or keyboards may read it — clear the clipboard soon after use.';

  @override
  String get setup_copy_failed_notice =>
      'Copy failed, please retry. Do not continue until the copy succeeds';

  @override
  String setup_create_failed(Object message) {
    return 'Creation failed: $message';
  }

  @override
  String get setup_create_failed_fallback => 'Please retry';

  @override
  String get setup_recovery_title => 'Save your recovery key';

  @override
  String get setup_recovery_intro =>
      'The recovery key is shown only once. It is the only way to get your data back if you forget the master password — write it down and store it offline.';

  @override
  String get setup_recovery_saved_confirm =>
      'I have written down and safely stored my recovery key';

  @override
  String get setup_kdf_title => 'Key derivation strength';

  @override
  String get setup_kdf_intro =>
      'Argon2id makes offline cracking as expensive as possible; on first creation the device calibrates the timing automatically.';

  @override
  String get setup_kdf_standard_title => 'Standard tier (recommended)';

  @override
  String get setup_kdf_standard_tag => 'Recommended';

  @override
  String get setup_kdf_standard_desc =>
      'Argon2id · 256 MiB · t=4 · p=2 · unlock takes about 1–2 s';

  @override
  String get setup_kdf_low_title => 'Low-end tier';

  @override
  String get setup_kdf_low_desc =>
      'Argon2id · 32 MiB · t=3 · p=1 · optional for low-memory devices, weaker brute-force resistance';

  @override
  String get setup_hardware_binding_title => 'On-device hardware binding';

  @override
  String get setup_hardware_binding_desc =>
      'On creation the master key is automatically protected by Android Keystore. After switching devices, uninstalling/reinstalling, or clearing app data, the master password no longer works and must be reset with the recovery key.';

  @override
  String get lock_local_only_badge => 'This device only';

  @override
  String get lock_welcome_title => 'Welcome back';

  @override
  String get lock_locked_title => 'Account locked';

  @override
  String get lock_subtitle =>
      'Enter your master password to unlock your local encrypted vault';

  @override
  String get lock_locked_subtitle =>
      'Too many failed attempts; the account is locked. Reset the master password with your recovery key to unlock again. Your data has not been deleted.';

  @override
  String get lock_password_card_title => 'Enter master password';

  @override
  String get lock_password_hint => 'Enter your master password';

  @override
  String get lock_password_error => 'Incorrect password';

  @override
  String lock_retry_countdown(Object seconds) {
    return 'Please retry in $seconds seconds';
  }

  @override
  String get lock_unlock_button => 'Unlock';

  @override
  String get lock_recover_reset_button => 'Recover & reset with recovery key';

  @override
  String get lock_recover_reset_hint =>
      'After the recovery key resets the master password you can unlock immediately; your data is unaffected';

  @override
  String get lock_recover_button => 'Recover with recovery key';

  @override
  String get lock_footer_trust =>
      'AES-256-GCM · Argon2id · Data stays on this device only';

  @override
  String get lock_root_warning_title => 'This device may have a root risk';

  @override
  String get lock_root_warning_desc =>
      'Signs such as su / Magisk / test-keys were found. Results are for reference only and not guaranteed 100% accurate — false positives and misses can occur. Root may weaken on-device protection; make sure you trust this device before entering your master password.';

  @override
  String get lock_root_checking =>
      'Checking device environment… Results are for reference only and not guaranteed 100% accurate.';

  @override
  String get lock_root_unavailable =>
      'Security note: the device environment cannot be confirmed right now; results are for reference only and not guaranteed 100% accurate.';

  @override
  String get lock_root_none_found =>
      'Security note: no root signs detected; results are for reference only, not guaranteed 100% accurate, and may miss threats.';

  @override
  String get recovery_page_title => 'Recover with recovery key';

  @override
  String get recovery_key_input_desc =>
      'Enter your 64-character recovery key (8 groups of 8 hex characters); dashes and case are ignored.';

  @override
  String get recovery_new_password_title => 'Set a new master password';

  @override
  String get recovery_new_password_desc =>
      'After recovery you must set a new master password and rebind this device\'s hardware key; the old master password stops working immediately. Your encrypted data is not rewritten.';

  @override
  String recovery_new_password_hint(Object min) {
    return 'New master password (at least $min characters; avoid common phrases and simple patterns)';
  }

  @override
  String get recovery_confirm_password_hint => 'Re-enter new master password';

  @override
  String get recovery_mismatch_error =>
      'The two new master passwords do not match';

  @override
  String get recovery_footer_note =>
      'The recovery key only rebuilds vault access; it never modifies your encrypted data. After a device change or losing this device\'s hardware key, reset the master password here and rebind this device.';

  @override
  String get recovery_error_invalid_key => 'Invalid recovery key';

  @override
  String get recovery_error_reset_failed => 'Reset failed, please retry';

  @override
  String get recovery_only_hint =>
      'The next unlock still needs the recovery key; once hardware is recovered, return here to reset the master password and rebind this device. For now you can recover access only to export your data.';

  @override
  String get recovery_only_button =>
      'Recover access only (keep master password)';

  @override
  String get recovery_reset_button => 'Verify & reset master password';

  @override
  String get video_speed_title => 'Playback speed';

  @override
  String get video_speed_description =>
      'Applies immediately to the current video and becomes the default speed for videos opened later. Long-press speed also returns to this value when released.';

  @override
  String get video_speed_slow => 'Slow';

  @override
  String get video_speed_normal => 'Normal';

  @override
  String get video_speed_browse => 'Quick scan';

  @override
  String get video_media_title => 'CipherShield · Encrypted video';

  @override
  String get video_error_vault_locked => 'Vault is locked';

  @override
  String video_error_playback(Object error) {
    return 'Cannot play: $error';
  }

  @override
  String get video_album_none => 'Not in any album';

  @override
  String video_album_names(Object names) {
    return 'Album: $names';
  }

  @override
  String get video_tooltip_move_to_album => 'Move to album';

  @override
  String get video_tooltip_export => 'Export file';

  @override
  String get video_tooltip_fill => 'Fill screen · tap to fit';

  @override
  String get video_tooltip_fit => 'Fit screen · tap to fill';

  @override
  String get video_tooltip_previous => 'Previous episode';

  @override
  String video_tooltip_rewind(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Rewind $seconds seconds',
      one: 'Rewind 1 second',
    );
    return '$_temp0';
  }

  @override
  String get video_tooltip_play => 'Play';

  @override
  String get video_tooltip_pause => 'Pause';

  @override
  String video_tooltip_forward(num seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Forward $seconds seconds',
      one: 'Forward 1 second',
    );
    return '$_temp0';
  }

  @override
  String get video_tooltip_next => 'Next episode';

  @override
  String get video_tooltip_mute => 'Mute';

  @override
  String get video_tooltip_unmute => 'Unmute';

  @override
  String get video_tooltip_loop_off => 'Repeat one';

  @override
  String get video_tooltip_loop_on => 'Turn off repeat one';

  @override
  String get video_tooltip_pip => 'Picture-in-picture';

  @override
  String get video_locating => 'Locating…';

  @override
  String video_time_fine(Object time) {
    return 'Fine $time';
  }

  @override
  String get video_hud_max => 'Max';

  @override
  String get video_hud_min => 'Min';

  @override
  String get viewer_item_undecryptable => 'This item cannot be decrypted';

  @override
  String viewer_decrypt_error(Object error) {
    return 'Decryption failed: $error';
  }

  @override
  String get viewer_empty => 'No images to view';

  @override
  String viewer_top_counter(Object current, Object size, Object total) {
    return '$current/$total · $size';
  }

  @override
  String get viewer_gesture_hint =>
      'Swipe left or right to turn pages · side arrows or taps · swipe down to close';

  @override
  String get viewer_previous_image => 'Previous image';

  @override
  String get viewer_next_image => 'Next image';

  @override
  String get viewer_favorite_add => 'Add to favorites';

  @override
  String get viewer_favorite_remove => 'Remove from favorites';

  @override
  String get viewer_add_to_album => 'Add to album…';

  @override
  String get viewer_rename => 'Rename';

  @override
  String get viewer_view_info => 'View info';

  @override
  String get viewer_edit_image => 'Edit image';

  @override
  String get viewer_edit_image_description =>
      'Crop, rotate, color adjustments, filters and doodles';

  @override
  String get viewer_edit_source_unreadable =>
      'Cannot read the original image; editing is unavailable for now';

  @override
  String get viewer_export_file => 'Export file…';

  @override
  String get viewer_export_file_tooltip => 'Export file';

  @override
  String get viewer_export_description =>
      'Choose where to save; streamed decryption export';

  @override
  String get viewer_move_to_trash => 'Move to recycle bin';

  @override
  String get viewer_info_title => 'Entry info';

  @override
  String get viewer_info_file_name => 'File name';

  @override
  String get viewer_info_size => 'Size';

  @override
  String get viewer_info_dimensions => 'Dimensions';

  @override
  String get viewer_info_import_time => 'Imported at';

  @override
  String get viewer_info_album => 'Album';

  @override
  String get viewer_info_album_none => 'Not in any album';

  @override
  String get viewer_info_album_separator => ', ';

  @override
  String get viewer_info_note => 'Note';

  @override
  String get viewer_info_note_none => 'None';

  @override
  String get viewer_info_type => 'Type';

  @override
  String get viewer_info_binary_preview =>
      'Binary file / built-in preview not supported';

  @override
  String get viewer_info_source_path => 'Source path';

  @override
  String viewer_editor_open_error(Object error) {
    return 'Cannot open image: $error';
  }

  @override
  String viewer_editor_process_error(Object error) {
    return 'Processing failed, please retry: $error';
  }

  @override
  String get viewer_editor_discard_title => 'Discard these edits?';

  @override
  String get viewer_editor_discard_message =>
      'Unsaved adjustments, crops and doodles will be lost; the original in the vault is not affected.';

  @override
  String get viewer_editor_continue_editing => 'Keep editing';

  @override
  String get viewer_editor_discard => 'Discard';

  @override
  String get viewer_editor_save_locked =>
      'The vault is locked; the edited copy cannot be saved';

  @override
  String viewer_editor_save_error(Object error) {
    return 'Save failed: $error';
  }

  @override
  String get viewer_editor_save_interrupted =>
      'The vault is locked; the edit was not saved';

  @override
  String get viewer_editor_stage_render => 'Rendering full-resolution image…';

  @override
  String get viewer_editor_stage_encrypt =>
      'Encrypting and writing to the vault…';

  @override
  String get viewer_editor_back => 'Back';

  @override
  String get viewer_editor_undo => 'Undo';

  @override
  String get viewer_editor_redo => 'Redo';

  @override
  String get viewer_editor_save => 'Save';

  @override
  String get viewer_editor_unavailable => 'Image unavailable';

  @override
  String get viewer_editor_retry => 'Retry';

  @override
  String get viewer_editor_tool_adjust => 'Adjust';

  @override
  String get viewer_editor_tool_filter => 'Filters';

  @override
  String get viewer_editor_tool_crop => 'Crop';

  @override
  String get viewer_editor_tool_draw => 'Doodle';

  @override
  String get viewer_editor_tool_transform => 'Rotate';

  @override
  String get viewer_editor_color_adjust => 'Color adjustments';

  @override
  String get viewer_editor_adjust_reset => 'Reset';

  @override
  String get viewer_editor_adjust_brightness => 'Brightness';

  @override
  String get viewer_editor_adjust_contrast => 'Contrast';

  @override
  String get viewer_editor_adjust_saturation => 'Saturation';

  @override
  String get viewer_editor_adjust_warmth => 'Warmth';

  @override
  String get viewer_editor_crop_ratio_title => 'Crop ratio';

  @override
  String get viewer_editor_crop_free => 'Free';

  @override
  String get viewer_editor_crop_original => 'Original';

  @override
  String get viewer_editor_crop_hint =>
      'Drag the corners to resize; drag inside the box to move it.';

  @override
  String get viewer_editor_crop_apply => 'Apply crop';

  @override
  String get viewer_editor_brush_color => 'Brush color';

  @override
  String get viewer_editor_brush_size => 'Stroke width';

  @override
  String get viewer_editor_brush_thin => 'Thin';

  @override
  String get viewer_editor_brush_medium => 'Medium';

  @override
  String get viewer_editor_brush_thick => 'Thick';

  @override
  String get viewer_editor_draw_hint =>
      'Drag on the image to doodle; release to finish a stroke. Use undo/redo at the top right.';

  @override
  String get viewer_editor_rotate_left => 'Rotate left 90°';

  @override
  String get viewer_editor_rotate_right => 'Rotate right 90°';

  @override
  String get viewer_editor_flip_h => 'Flip horizontally';

  @override
  String get viewer_editor_flip_v => 'Flip vertically';

  @override
  String get viewer_editor_transform_hint =>
      'Rotation and flipping can be combined freely; the original stays unchanged and saving creates a new encrypted copy.';

  @override
  String get viewer_editor_saving_title => 'Saving the edited copy';

  @override
  String get viewer_editor_saving_note =>
      'The original will not be overwritten.';

  @override
  String get viewer_pdf_empty => 'PDF data is empty; cannot preview';

  @override
  String viewer_pdf_total_pages(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Total $count pages',
      one: 'Total 1 page',
    );
    return '$_temp0';
  }

  @override
  String viewer_pdf_page_indicator(Object page, Object total) {
    return 'Page $page of $total';
  }

  @override
  String get backup_title => 'Full vault backup & restore';

  @override
  String get backup_clear_data_warning =>
      'Backups are stored in the app\'s internal storage; the system\'s \"Clear app data\" or uninstalling will delete them too. Export them to a system folder / cloud drive regularly.';

  @override
  String get backup_format_description =>
      'CBBX v1 full backup: includes vault.meta, index.enc, all ciphertext objects and thumbnails. The backup is protected only by your master password (no hardware binding): after switching phones, clearing data, or losing the local hardware key, the master password can restore it directly. Keep the backup file and master password safe. ⚠ The backup allows offline brute-forcing of the master password (Argon2id passphrase cost only) — use a strong master password.';

  @override
  String get backup_hardware_hint =>
      'After restoring to this device, the first successful unlock rebuilds hardware binding automatically (a new hardware key with a random session key). Legacy v1 backups are also protected only by the master password and restore directly; legacy app versions cannot unlock the new backup format.';

  @override
  String backup_last_backup_at(Object time) {
    return 'Last successful backup: $time';
  }

  @override
  String get backup_last_none => 'Not backed up yet';

  @override
  String get backup_create_button => 'Create full backup';

  @override
  String get backup_export_latest_button =>
      'Export latest backup to system folder';

  @override
  String get backup_list_title => 'Available backups';

  @override
  String get backup_list_empty => 'No backups yet';

  @override
  String get backup_restore_tip =>
      'Tip: save a backup of the current vault before restoring; restoring replaces the current data.';

  @override
  String get backup_action_export => 'Export';

  @override
  String get backup_delete_action => 'Delete backup';

  @override
  String backup_init_failed(Object error) {
    return 'Initialization failed: $error';
  }

  @override
  String get backup_status_creating => 'Generating unbound backup…';

  @override
  String backup_status_backup_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return 'Backing up $percent% ($current / $total)';
  }

  @override
  String backup_status_backup_done(Object after, Object before, Object count) {
    return 'Backup complete: $count files, $before → $after; the backup is still in the app\'s internal storage — export it to a system folder / cloud drive';
  }

  @override
  String backup_snack_created(Object path) {
    return 'Full backup created: $path\nThe backup is stored in the app\'s internal storage; \"Clear app data\" or uninstalling will delete it too. Export it to a system folder / cloud drive.';
  }

  @override
  String backup_status_failed(Object error) {
    return 'Backup failed: $error';
  }

  @override
  String get backup_restore_title => 'Restore the full vault from this backup?';

  @override
  String backup_restore_content(Object fileName) {
    return 'The backup $fileName will replace the entire current vault, and the current session will lock immediately.\n\nAfter restoring, unlock with the master password / recovery key / duress password from the time the backup was created.\nThe backup is protected only by the master password (no hardware binding): after switching phones, reinstalling, or clearing app data, the master password used when the backup was created restores it directly; the first unlock after a successful restore rebuilds the local hardware binding automatically.\n⚠ The backup allows offline brute-forcing of the master password — keep the backup file and master password safe.\nThis operation overwrites all current data and cannot be undone.';
  }

  @override
  String get backup_restore_confirm => 'Restore';

  @override
  String get backup_status_restoring => 'Verifying and restoring…';

  @override
  String backup_status_restore_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return 'Restoring $percent% ($current / $total)';
  }

  @override
  String get backup_snack_restored =>
      'Restore complete. Unlock with the backup\'s master password; if it does not work, reset with the recovery key (the local hardware key may not match).';

  @override
  String get backup_error_truncated =>
      'Restore failed: backup truncated (incomplete backup)';

  @override
  String backup_status_restore_failed(Object error) {
    return 'Restore failed: $error';
  }

  @override
  String backup_export_missing(Object fileName) {
    return 'Export failed: backup file no longer exists: $fileName';
  }

  @override
  String get backup_status_pick_location => 'Choose where to save the export…';

  @override
  String backup_status_export_progress(
    Object current,
    Object percent,
    Object total,
  ) {
    return 'Exporting $percent% ($current / $total)';
  }

  @override
  String backup_status_export_done(Object dest, Object size) {
    return 'Export complete: $dest ($size)\nThe exported copy is in a system folder / cloud drive; clearing app data will not affect it.';
  }

  @override
  String backup_snack_exported(Object dest) {
    return 'Backup exported to: $dest';
  }

  @override
  String get backup_delete_title => 'Delete this backup?';

  @override
  String backup_delete_content(Object fileName, Object size) {
    return '$fileName\nSize: $size\n\nThis backup will be overwritten 3 times (random → zero → random) before deletion to reduce the chance of recovery by forensic tools; data in the current vault is not affected.';
  }

  @override
  String backup_status_deleted(Object fileName) {
    return 'Backup deleted: $fileName';
  }

  @override
  String backup_status_delete_failed(Object error) {
    return 'Failed to delete backup: $error';
  }

  @override
  String get backup_verify_master_title => 'Verify master password';

  @override
  String get backup_verify_master_hint =>
      'Enter the master password to create a backup protected only by it';

  @override
  String backup_biometric_confirm(Object fileName) {
    return 'Confirm export of \"$fileName\"?';
  }

  @override
  String get backup_export_cancelled => 'Export cancelled';

  @override
  String get backup_progress_title_exporting => 'Exporting';

  @override
  String get backup_status_preparing => 'Preparing export…';

  @override
  String backup_progress_bytes(Object current, Object total) {
    return 'Exported $current / $total';
  }

  @override
  String get backup_progress_hint =>
      'Streaming decryption to the target. Please do not lock the screen or leave the app.';

  @override
  String get backup_title_done => 'Export complete';

  @override
  String get backup_title_failed => 'Export failed';

  @override
  String backup_result_summary(
    String exifStripped,
    Object fileName,
    Object size,
  ) {
    String _temp0 = intl.Intl.selectLogic(exifStripped, {
      'true': '\' · EXIF stripped\'',
      'other': '',
    });
    return '$fileName\nTotal $size$_temp0';
  }

  @override
  String get backup_result_plain_warning =>
      'The exported file is decrypted plaintext. Keep it safe.';

  @override
  String backup_confirm_partial_export(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return 'Encrypt and export $_temp0?';
  }

  @override
  String get backup_set_export_password_title => 'Set export password';

  @override
  String backup_set_export_password_desc(Object count) {
    return 'An encrypted package (.cbbx) of $count files will be exported. The export password is independent of the master password: decryption tools / restore require it, and it **cannot be recovered if forgotten**. Keep it safe.';
  }

  @override
  String get backup_export_password_hint =>
      'Export password (at least 12 characters)';

  @override
  String get backup_export_password_confirm_hint => 'Re-enter export password';

  @override
  String get backup_export_password_mismatch =>
      'The two export passwords do not match';

  @override
  String get backup_start_export => 'Start export';

  @override
  String backup_status_packing(Object current, Object total) {
    return 'Encrypting and packing $current / $total';
  }

  @override
  String backup_status_packing_named(
    Object current,
    Object name,
    Object total,
  ) {
    return 'Encrypting and packing $current / $total: $name';
  }

  @override
  String get backup_status_writing => 'Writing encrypted package…';

  @override
  String get backup_status_saving => 'Saving to target location…';

  @override
  String backup_status_done_dest(Object dest, Object size) {
    return 'Export complete: $dest ($size)';
  }

  @override
  String get backup_title_encrypting => 'Encrypting export';

  @override
  String get backup_title_saving => 'Saving';

  @override
  String get backup_done_password_reminder =>
      'The package is protected by the export password — remember it; it cannot be opened once forgotten.';

  @override
  String get backup_export_encrypted => 'Encrypted export';

  @override
  String get password_change_desc =>
      'Verify the old password, then set a new one; encrypted data is unaffected (only the root key is re-wrapped).';

  @override
  String get password_old_hint => 'Old password';

  @override
  String password_new_hint(Object minLength) {
    return 'New password (at least $minLength characters, avoid common passphrases and simple patterns)';
  }

  @override
  String get password_confirm_new_hint => 'Re-enter new password';

  @override
  String get password_change_confirm => 'Confirm change';

  @override
  String get password_changed_snack => 'Master password changed';

  @override
  String get password_generator_filled_notice =>
      'Generated and filled into the new-password and confirmation fields (content hidden); copy and save it first — it cannot be viewed again after you confirm.';

  @override
  String get password_generate => 'Generate strong password';

  @override
  String get password_regenerate => 'Regenerate';

  @override
  String get password_copy => 'Copy password';

  @override
  String get password_strength_empty_label => 'Strength';

  @override
  String get password_strength_semantic_empty =>
      'Password strength: not entered';

  @override
  String password_strength_semantic(Object label) {
    return 'Password strength: $label';
  }

  @override
  String get password_duress_desc =>
      'Used to enter a separate vault when coerced; it cannot be used to recover your real data.';

  @override
  String password_duress_update_hint(Object minLength) {
    return 'Enter a new duress password to update the current setting; updating resets the contents of the separate decoy vault. It should differ clearly from the master password and be at least $minLength characters; it cannot be recovered if forgotten.';
  }

  @override
  String password_duress_create_hint(Object minLength) {
    return 'Set a duress password of at least $minLength characters that differs from your master password. Entering it opens a separate decoy vault where you can import your own content normally; the real index, files and keys are never opened.';
  }

  @override
  String password_duress_new_hint(Object minLength) {
    return 'New duress password (at least $minLength characters)';
  }

  @override
  String password_duress_hint(Object minLength) {
    return 'Duress password (at least $minLength characters)';
  }

  @override
  String get password_duress_confirm_hint => 'Re-enter duress password';

  @override
  String get password_duress_update_btn => 'Update duress password';

  @override
  String get password_duress_enable_btn => 'Enable duress password';

  @override
  String get password_duress_clear_btn => 'Turn off and clear duress password';

  @override
  String get password_duress_required => 'Enter a duress password';

  @override
  String get password_duress_mismatch =>
      'The two duress passwords do not match';

  @override
  String get password_duress_updated => 'Duress password updated';

  @override
  String get password_duress_enabled => 'Duress password enabled';

  @override
  String get password_duress_cleared => 'Duress password turned off';

  @override
  String get password_duress_clear_title => 'Turn off the duress password?';

  @override
  String get password_duress_clear_content =>
      'From then on this password is treated as an ordinary wrong password and no longer opens the empty vault. The separate decoy vault contents are cleared as well; the real master password, recovery key and real data are unchanged.';

  @override
  String get password_confirm_close => 'Confirm turn-off';

  @override
  String get password_delete_desc =>
      'Entering it fully destroys the main account data; the UI becomes an empty decoy with no destruction notice.';

  @override
  String get password_delete_risk_warning =>
      'HIGH RISK: entering the delete password permanently destroys the real vault, the separate decoy vault, in-app backups, the security log and settings; neither the master password nor the recovery key can recover them. Externally exported files are out of scope.\nThe key material is destroyed first, then three-pass overwrite (random → zero → random) runs in the background; the UI looks like an ordinary decoy with no progress/notices, and continues on next launch even if the app is force-stopped.';

  @override
  String password_delete_update_hint(Object minLength) {
    return 'Enter a new delete password to update the current setting; it must differ from the master and duress passwords and be at least $minLength characters.';
  }

  @override
  String password_delete_create_hint(Object minLength) {
    return 'Set a delete password of at least $minLength characters that differs from your master/duress passwords. If forgotten it cannot be turned off (you can only set a new one after unlocking with the master password).';
  }

  @override
  String password_delete_new_hint(Object minLength) {
    return 'New delete password (at least $minLength characters)';
  }

  @override
  String password_delete_hint(Object minLength) {
    return 'Delete password (at least $minLength characters)';
  }

  @override
  String get password_delete_confirm_hint => 'Re-enter delete password';

  @override
  String get password_delete_update_btn => 'Update delete password';

  @override
  String get password_delete_enable_btn => 'Enable delete password';

  @override
  String get password_delete_clear_btn =>
      'Turn off delete password (no data is deleted)';

  @override
  String get password_delete_required => 'Enter a delete password';

  @override
  String get password_delete_mismatch =>
      'The two delete passwords do not match';

  @override
  String get password_delete_update_confirm_title =>
      'Update the delete password?';

  @override
  String get password_delete_enable_confirm_title =>
      'Enable the delete password?';

  @override
  String get password_delete_confirm_content =>
      'Entering the delete password on the lock screen immediately starts full destruction of the real main account data: the real vault, the separate decoy vault, in-app backups, the security log and settings; it is unrecoverable and neither the master password nor the recovery key can retrieve it.\n\nDestruction destroys the key material first, then overwrites three times in the background. The UI switches to an empty decoy and shows no destruction notice whatsoever.';

  @override
  String get password_delete_confirm_save => 'I understand, save';

  @override
  String get password_delete_updated => 'Delete password updated';

  @override
  String get password_delete_enabled => 'Delete password enabled';

  @override
  String get password_delete_cleared => 'Delete password turned off';

  @override
  String get password_delete_clear_title => 'Turn off the delete password?';

  @override
  String get password_delete_clear_content =>
      'This only removes the delete-password verifier; no data, backups or keys are deleted. From then on this password is treated as an ordinary wrong password.';

  @override
  String get rename_hint => 'New file name';

  @override
  String rename_done(Object name) {
    return 'Renamed to \"$name\"';
  }

  @override
  String get common_select_all => 'Select all';

  @override
  String get common_deselect_all => 'Clear selection';

  @override
  String get common_exit => 'Exit';

  @override
  String get common_search => 'Search';

  @override
  String get common_close => 'Close';

  @override
  String get batch_add_to_album => 'Add to album';

  @override
  String get memory_card_title => 'Memory in use';

  @override
  String get memory_refresh_tooltip => 'Re-measure memory in use';

  @override
  String get memory_usage_caption => 'Current app usage';

  @override
  String memory_legend_private(Object size) {
    return 'Private $size';
  }

  @override
  String memory_legend_shared(Object size) {
    return 'Shared $size';
  }

  @override
  String memory_legend_app(Object size) {
    return 'App $size';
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
    return '$month/$day';
  }

  @override
  String get backdrop_preset_classic => 'Classic light';

  @override
  String get backdrop_preset_dawn => 'Dawn';

  @override
  String get backdrop_preset_ocean => 'Sea mist';

  @override
  String get backdrop_preset_forest => 'Pine forest';

  @override
  String get backdrop_preset_dusk => 'Dusk';

  @override
  String get backdrop_preset_sand => 'Warm sand';

  @override
  String get common_save => 'Save';

  @override
  String get security_fail_policy_options_summary =>
      'Three tiers: Lock (recommended · data not destroyed) / Lock and destroy (old \"self-destruct\" · irreversible) / Delay only (no lock, no destroy)';

  @override
  String get memory_detail_refresh_tooltip => 'Re-measure';

  @override
  String memory_cache_cleared(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count image decode caches',
      one: '1 image decode cache',
    );
    return 'Cleared $_temp0 (memory may drop with a delay)';
  }

  @override
  String get memory_cache_none => 'No image cache to clear';

  @override
  String get memory_rss_total_label => 'Total · resident memory (RSS)';

  @override
  String get memory_legend_hint_split =>
      'Bar length is total resident memory, split into private / shared. Private pages belong only to this process; shared pages are shared with the Flutter engine and system libraries and cannot (or should not) be cleared.';

  @override
  String get memory_legend_hint_plain =>
      'This device does not allow reading /proc/self/smaps_rollup details, so only the RSS total is shown without a split estimate.';

  @override
  String get memory_section_composition => 'Memory composition';

  @override
  String get memory_caption_measured => 'Measured via smaps_rollup';

  @override
  String get memory_caption_unreadable => 'Details unavailable';

  @override
  String get memory_row_private => 'Private memory';

  @override
  String get memory_note_private =>
      'Pages available to this process only (Private_Clean + Private_Dirty)';

  @override
  String get memory_row_shared => 'Shared memory';

  @override
  String get memory_note_shared =>
      'Pages shared with the system and the Flutter engine (Shared_Clean + Shared_Dirty)';

  @override
  String get memory_row_pss => 'Proportional share (PSS)';

  @override
  String get memory_note_pss =>
      'Shared pages are apportioned across sharing processes — closer to how the system sees \"app usage\"';

  @override
  String get memory_row_rss => 'Resident memory (RSS)';

  @override
  String get memory_note_rss =>
      'This system does not allow reading /proc details';

  @override
  String get memory_section_process => 'Process overview';

  @override
  String get memory_row_current => 'Current usage';

  @override
  String get memory_note_current => 'ProcessInfo.currentRss (RSS)';

  @override
  String get memory_row_peak => 'Peak usage';

  @override
  String get memory_note_peak => 'Highest since process start (MaxRSS / VmHWM)';

  @override
  String get memory_row_headroom => 'Peak headroom';

  @override
  String get memory_note_headroom => 'Difference between peak and current RSS';

  @override
  String get memory_section_cache => 'Runtime caches';

  @override
  String get memory_row_image_cache => 'Image decode cache';

  @override
  String get memory_note_cache_empty =>
      'None (Flutter ImageCache currently holds 0 images)';

  @override
  String memory_note_cache_count(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count images · clear with the button below',
      one: '1 image · clear with the button below',
    );
    return '$_temp0';
  }

  @override
  String get memory_row_thumb_cache => 'Thumbnail memory LRU';

  @override
  String get memory_note_thumb_cache =>
      'CipherShield encrypted thumbnail memory cache (cap 32 MB); reloads after leaving the gallery';

  @override
  String get memory_cache_releasing => 'Clearing…';

  @override
  String get memory_release_cache_btn => 'Clear image cache';

  @override
  String get memory_detail_footnote =>
      'RSS includes shared mappings such as the Flutter engine and graphics libraries, so it is usually larger than the \"app usage\" shown in system settings; PSS apportions shared pages and is closer to actual usage. Memory details auto-refresh every 3 seconds and can be re-measured by pulling down. Clearing the image cache only affects decoded bitmaps and never deletes thumbnail ciphertext or gallery data.';

  @override
  String get common_confirm => 'Confirm';

  @override
  String get folder_create => 'New folder';

  @override
  String get folder_name_hint => 'Folder name';

  @override
  String folder_create_failed(Object error) {
    return 'Failed to create folder: $error';
  }

  @override
  String get folder_rename_title => 'Rename folder';

  @override
  String folder_rename_failed(Object error) {
    return 'Failed to rename: $error';
  }

  @override
  String get folder_delete_title => 'Delete folder';

  @override
  String folder_delete_message(num files, Object name, num subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: 'subfolders',
      one: 'subfolder',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: ', and $subfolders $_temp0',
      zero: '',
    );
    String _temp2 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: 'subfolders',
      one: 'subfolder',
    );
    String _temp3 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: ', and $subfolders $_temp2',
      zero: '',
    );
    String _temp4 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: '$subfolders subfolders',
      zero: '',
    );
    String _temp5 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files files$_temp1',
      one: '$files file$_temp3',
      zero: '$_temp4',
    );
    return 'Folder \"$name\" contains $_temp5, and its files will be moved to the trash so you can restore them at any time.';
  }

  @override
  String get folder_delete_confirm => 'Delete';

  @override
  String folder_deleted_snack(Object name) {
    return 'Deleted folder \"$name\"';
  }

  @override
  String folder_delete_failed(Object error) {
    return 'Failed to delete folder: $error';
  }

  @override
  String get folder_move_to => 'Move to folder';

  @override
  String get folder_pick_parent_hint => 'Choose a new parent folder';

  @override
  String get folder_root => 'Root';

  @override
  String get folder_default_name => 'Folder';

  @override
  String folder_moved_snack(Object name) {
    return 'Moved to \"$name\"';
  }

  @override
  String folder_move_failed(Object error) {
    return 'Failed to move: $error';
  }

  @override
  String folder_created_snack(Object name) {
    return 'Created folder \"$name\"';
  }

  @override
  String get folder_empty_title => 'This folder is empty';

  @override
  String get folder_empty_message =>
      'Move files here, or imported files will land in this folder.';

  @override
  String get folder_no_files => 'This folder has no files yet';

  @override
  String get folder_crumb_root => 'Root';

  @override
  String folder_card_counts(num files, num subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files files',
      one: '$files file',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: ' · $subfolders subfolders',
      one: ' · 1 subfolder',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String get folder_unnamed => 'Untitled folder';

  @override
  String folder_err_not_found(Object id) {
    return 'Target folder does not exist: $id';
  }

  @override
  String get folder_err_cycle =>
      'Cannot move a folder into itself or its subfolders';

  @override
  String get audio_error_title => 'Audio cannot be played';

  @override
  String get audio_error_detail =>
      'The file may be corrupted or the format is not yet supported';

  @override
  String audio_track_index(Object index, Object total) {
    return '$index/$total tracks';
  }

  @override
  String get audio_tooltip_prev => 'Previous track';

  @override
  String get audio_tooltip_next => 'Next track';

  @override
  String get archive_unsupported =>
      'Preview not available; export the file and open it with an external app';

  @override
  String get archive_corrupt =>
      'Cannot open archive: the file is damaged or not a valid archive format';

  @override
  String get archive_empty_title => 'No files in this archive';

  @override
  String get archive_empty_hint => 'This archive has no browsable entries';

  @override
  String get archive_unknown_format =>
      'Unrecognized archive format; preview is not available';

  @override
  String get archive_preview_pending => 'Not previewable';

  @override
  String get archive_not_previewable =>
      'Not previewable; extract it and open it with an external app';

  @override
  String get archive_locked => 'The vault is locked. Unlock it and try again.';

  @override
  String get archive_text_unreadable =>
      'Cannot preview this file: too large or not plain text';

  @override
  String get archive_extracting_title => 'Extracting to vault…';

  @override
  String get archive_extracting_hint =>
      'Plaintext stays in memory only; entries are encrypted when saved to the vault';

  @override
  String get archive_extract_done_title => 'Extraction complete';

  @override
  String get archive_extract_failed_title => 'Extraction failed';

  @override
  String archive_export_done(Object count) {
    return '$count files exported to the system folder';
  }

  @override
  String archive_export_cancelled(Object count) {
    return 'Export cancelled ($count files exported)';
  }

  @override
  String archive_extract_snack(Object count) {
    return '$count files extracted to the vault';
  }

  @override
  String archive_selected_count(Object count) {
    return '$count files selected';
  }

  @override
  String get archive_select => 'Select';

  @override
  String get archive_extract_action => 'Extract to vault';

  @override
  String get archive_export_action => 'Export to system folder';

  @override
  String get archive_back_up_tooltip => 'Up one level';

  @override
  String get archive_image_decode_error => 'Cannot decode this image';

  @override
  String get archive_folder_label => 'Folder';

  @override
  String archive_bomb_entries(Object max) {
    return 'Archive has more than $max entries; opening was refused (suspected zip bomb)';
  }

  @override
  String archive_bomb_entry_size(Object size) {
    return 'A single file expands beyond $size; extraction was refused (suspected zip bomb)';
  }

  @override
  String archive_bomb_total(Object size) {
    return 'Total expanded size exceeds $size; extraction was refused (suspected zip bomb)';
  }

  @override
  String archive_entry_missing(Object path) {
    return 'Entry not found in archive: $path';
  }

  @override
  String archive_extract_failed_summary(Object count, Object error) {
    return 'Extraction failed: $error ($count files imported)';
  }

  @override
  String archive_export_interrupted(Object count, Object error) {
    return 'Export interrupted: $error ($count files exported)';
  }

  @override
  String archive_extract_error(Object error) {
    return 'Extraction failed: $error';
  }

  @override
  String archive_extract_done_summary(Object count) {
    return '$count files encrypted and saved to the vault';
  }

  @override
  String archive_extract_failed_list(Object count, Object details) {
    return '$count failed: $details';
  }

  @override
  String get office_error_corrupt =>
      'The file is damaged or not a valid Office document';

  @override
  String get office_error_unsupported =>
      'This Office file type is not supported yet';

  @override
  String get office_empty => 'This file has no displayable content';

  @override
  String get office_sheet_empty => 'This worksheet has no content';

  @override
  String office_page_indicator(Object current, Object total) {
    return 'Page $current of $total';
  }

  @override
  String get office_prev_page => 'Previous page';

  @override
  String get office_next_page => 'Next page';

  @override
  String office_sheet_default_name(Object index) {
    return 'Sheet $index';
  }

  @override
  String get epub_error => 'The file is damaged or not a valid EPUB file';

  @override
  String get epub_chapter_missing => 'Chapter content is missing';

  @override
  String get epub_chapter_empty => 'This chapter has no content';

  @override
  String get epub_toc => 'Contents';

  @override
  String get epub_prev_chapter => 'Previous chapter';

  @override
  String get epub_next_chapter => 'Next chapter';

  @override
  String epub_chapter_progress(Object current, Object total) {
    return 'Chapter $current of $total';
  }

  @override
  String epub_chapter_fallback_title(Object number) {
    return 'Chapter $number';
  }

  @override
  String get epub_start_reading => 'Start reading';

  @override
  String get epub_font_decrease => 'A-';

  @override
  String get epub_font_increase => 'A+';

  @override
  String get epub_image_placeholder => '[image]';

  @override
  String epub_image_alt(Object alt) {
    return '[image: $alt]';
  }

  @override
  String get markdown_empty => 'No content';

  @override
  String get markdown_action_source => 'Source';

  @override
  String get markdown_action_render => 'Rendered';
}
