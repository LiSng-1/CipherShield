#![cfg_attr(not(windows), allow(dead_code, unused_imports))]
#![cfg_attr(windows, windows_subsystem = "windows")]

// Windows-only GUI front-end (Win32 + rfd file dialogs) for the cbx_recover engine.
// Console-free (windows_subsystem) so double-clicking the portable exe opens a window
// directly. All crypto and output logic live in cbx_recover::*; this file only wires UI.

#[cfg(windows)]
mod win {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::OnceLock;
    use std::thread;

    use cbx_recover::{
        input_policy, BackupPackage, CancelToken, ExtractOptions, RecoverEvent, TOOL_VERSION,
    };
    use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
    use windows_sys::Win32::Graphics::Gdi::{
        GetStockObject, UpdateWindow, COLOR_WINDOW, DEFAULT_GUI_FONT,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::UI::Controls::BST_CHECKED;
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::EnableWindow;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW,
        GetWindowTextLengthW, GetWindowTextW, LoadCursorW,
        MessageBoxW, PostMessageW, PostQuitMessage, RegisterClassExW, SendMessageW, SetWindowTextW,
        ShowWindow, TranslateMessage, BM_GETCHECK, BM_SETCHECK, BN_CLICKED,
        BS_AUTOCHECKBOX, BS_PUSHBUTTON, CW_USEDEFAULT, ES_AUTOHSCROLL,
        ES_PASSWORD, IDC_ARROW, MB_ICONERROR, MB_ICONINFORMATION, MB_ICONWARNING, MB_OK,
        SW_SHOW, WM_CLOSE, WM_COMMAND, WM_DESTROY, WM_SETFONT, WNDCLASSEXW, WS_BORDER, WS_CAPTION,
        WS_CHILD, WS_MINIMIZEBOX, WS_OVERLAPPED, WS_SYSMENU, WS_TABSTOP, WS_VISIBLE,
    };

    const WM_APP_STATUS: u32 = 0x8000 + 1;
    const WM_APP_DONE: u32 = 0x8000 + 2;
    const WM_APP_INSPECTED: u32 = 0x8000 + 3;

    const ID_BACKUP_EDIT: usize = 101;
    const ID_SECRET_EDIT: usize = 102;
    const ID_OUT_EDIT: usize = 103;
    const ID_BACKUP_BTN: usize = 201;
    const ID_OUT_BTN: usize = 202;
    const ID_RECOVERY_CHK: usize = 203;
    const ID_START_BTN: usize = 204;

    #[derive(Clone, Copy)]
    struct Handles {
        main: isize,
        backup_edit: isize,
        secret_edit: isize,
        out_edit: isize,
        summary: isize,
        status: isize,
        backup_btn: isize,
        out_btn: isize,
        recovery_chk: isize,
        start_btn: isize,
    }

    /// 后台线程校验备份包后投递给 UI 线程的结果。
    struct InspectResult {
        text: String,
        hardware_bound: bool,
    }

    static HANDLES: OnceLock<Handles> = OnceLock::new();
    static BUSY: AtomicBool = AtomicBool::new(false);
    static CANCEL: OnceLock<CancelToken> = OnceLock::new();
    /// 用户在工作线程忙碌时点了关闭：等该线程收尾（写清单）后再销毁窗口。
    static CLOSE_REQUESTED: AtomicBool = AtomicBool::new(false);

    fn cancel_token() -> &'static CancelToken {
        CANCEL.get_or_init(CancelToken::new)
    }

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn set_text(hwnd: isize, s: &str) {
        let w = wide(s);
        unsafe {
            SetWindowTextW(hwnd as HWND, w.as_ptr());
        }
    }

    /// 原样读取输入框文本，不做任何裁剪。
    fn get_text_raw(hwnd: isize) -> String {
        unsafe {
            let len = GetWindowTextLengthW(hwnd as HWND);
            if len <= 0 {
                return String::new();
            }
            let mut buf = vec![0u16; len as usize + 1];
            let got = GetWindowTextW(hwnd as HWND, buf.as_mut_ptr(), len + 1);
            String::from_utf16_lossy(&buf[..got.max(0) as usize])
        }
    }

    /// 路径 / 输出目录输入：忽略首尾空白。
    fn get_text(hwnd: isize) -> String {
        input_policy::path_input(&get_text_raw(hwnd)).to_string()
    }

    /// 口令 / 恢复密钥输入：原样使用（首尾空格也是口令的一部分，与 App 保存一致）。
    fn get_secret(hwnd: isize) -> String {
        input_policy::secret_input(&get_text_raw(hwnd)).to_string()
    }

    fn message_box(hwnd: isize, text: &str, icon: u32) {
        let title = wide("密盾备份解密工具");
        let body = wide(text);
        unsafe {
            MessageBoxW(hwnd as HWND, body.as_ptr(), title.as_ptr(), MB_OK | icon);
        }
    }

    fn post_string(hwnd: isize, msg: u32, wparam: usize, text: String) {
        let ptr = Box::into_raw(Box::new(text)) as isize;
        unsafe {
            PostMessageW(hwnd as HWND, msg, wparam, ptr);
        }
    }

    fn post_inspect_result(hwnd: isize, result: InspectResult) {
        let ptr = Box::into_raw(Box::new(result)) as isize;
        unsafe {
            PostMessageW(hwnd as HWND, WM_APP_INSPECTED, 0, ptr);
        }
    }

    unsafe fn command(wparam: WPARAM) {
        let id = (wparam & 0xffff) as usize;
        let code = ((wparam >> 16) & 0xffff) as u32;
        if code != BN_CLICKED {
            return;
        }
        let Some(h) = HANDLES.get().copied() else {
            return;
        };
        if BUSY.load(Ordering::SeqCst) {
            return;
        }
        match id {
            ID_BACKUP_BTN => choose_backup(h),
            ID_OUT_BTN => choose_output(h),
            ID_START_BTN => start_decrypt(h),
            _ => {}
        }
    }

    fn choose_backup(h: Handles) {
        let picked = rfd::FileDialog::new()
            .set_title("选择 X 号整库备份包")
            .add_filter("密盾整库备份 (*.cbbx)", &["cbbx"])
            .add_filter("所有文件", &["*"])
            .pick_file();
        let Some(path) = picked else { return };
        set_text(h.backup_edit, &path.to_string_lossy());
        set_text(h.summary, "正在校验备份包结构…");
        // 大备份包的条目枚举可能耗时，放到工作线程里做，避免 UI 线程卡死。
        set_busy(h, true);
        let hwnd = h.main;
        thread::spawn(move || {
            let result = match BackupPackage::open(&path) {
                Ok(pkg) => {
                    let s = pkg.summary();
                    InspectResult {
                        text: format!(
                            "备份包校验通过：{} 个条目，数据 {}（{} 字节），备份包 {} 字节。\n{}。{}",
                            s.file_count,
                            cbx_recover::fmt_bytes(s.data_bytes),
                            s.data_bytes,
                            s.backup_bytes,
                            if s.hardware_bound {
                                "旧式硬件绑定格式：主密码需要原手机硬件密钥；本工具仅支持用该备份的恢复密钥解密（已自动勾选），没有恢复密钥则无法解密"
                            } else {
                                "硬件解绑格式：可用这份备份创建时的旧主密码或恢复密钥解密"
                            },
                            if s.has_recovery_slot { "保留了恢复密钥槽。" } else { "未保留恢复密钥槽。" }
                        ),
                        hardware_bound: s.hardware_bound,
                    }
                }
                Err(e) => InspectResult {
                    text: format!("备份包校验失败：{e}"),
                    hardware_bound: false,
                },
            };
            post_inspect_result(hwnd, result);
        });
    }

    fn choose_output(h: Handles) {
        let picked = rfd::FileDialog::new()
            .set_title("选择解密输出文件夹（建议新建一个空文件夹）")
            .pick_folder();
        if let Some(path) = picked {
            set_text(h.out_edit, &path.to_string_lossy());
        }
    }

    fn set_busy(h: Handles, busy: bool) {
        BUSY.store(busy, Ordering::SeqCst);
        let enabled = if busy { 0 } else { 1 };
        unsafe {
            for w in [
                h.backup_btn,
                h.out_btn,
                h.start_btn,
                h.recovery_chk,
                h.backup_edit,
                h.secret_edit,
                h.out_edit,
            ] {
                EnableWindow(w as HWND, enabled);
            }
        }
    }

    fn start_decrypt(h: Handles) {
        let backup = get_text(h.backup_edit);
        // 口令必须原样读取：App 原样保存密码，首尾空格也是密码的一部分。
        let secret = get_secret(h.secret_edit);
        let out = get_text(h.out_edit);
        if backup.is_empty() {
            message_box(h.main, "请先选择 X 后续的 .cbbx 备份包。", MB_ICONERROR);
            return;
        }
        if !std::path::Path::new(&backup).is_file() {
            message_box(h.main, "所选备份包文件不存在，请重新选择。", MB_ICONERROR);
            return;
        }
        if secret.is_empty() {
            message_box(
                h.main,
                "请输入这份备份创建时的旧主密码（如果勾选了“改用恢复密钥”，则输入恢复密钥）。",
                MB_ICONERROR,
            );
            return;
        }
        if out.is_empty() {
            message_box(h.main, "请选择解密输出位置（必须是新文件夹或空文件夹）。", MB_ICONERROR);
            return;
        }
        let use_recovery = unsafe {
            SendMessageW(h.recovery_chk as HWND, BM_GETCHECK, 0, 0) as u32 == BST_CHECKED as u32
        };
        let cancel = cancel_token();
        cancel.reset();
        CLOSE_REQUESTED.store(false, Ordering::SeqCst);
        set_busy(h, true);
        set_text(h.status, "正在打开备份包并验证口令，请稍候…");
        let hwnd = h.main;
        let status_hwnd = h.status;
        thread::spawn(move || {
            let progress_cancel = cancel.clone();
            // 用户已请求取消时不再用进度覆盖“正在安全取消…”提示。
            let progress = move |s: String| {
                if !progress_cancel.is_cancelled() {
                    post_string(hwnd, WM_APP_STATUS, 0, s);
                }
            };
            let result = (|| -> Result<(String, usize), String> {
                let pkg = BackupPackage::open(std::path::Path::new(&backup))
                    .map_err(|e| e.to_string())?;
                let vmk = if use_recovery {
                    pkg.unlock_recovery(&secret).map_err(|e| e.to_string())?
                } else {
                    pkg.unlock_password(&secret).map_err(|e| e.to_string())?
                };
                progress("口令验证通过，正在解密索引并恢复文件…".to_string());
                let options = ExtractOptions { include_recycled: true };
                let report = pkg
                    .decrypt_to_cancellable(
                        &vmk,
                        std::path::Path::new(&out),
                        &options,
                        &cancel,
                        &mut |ev| match ev {
                            RecoverEvent::Started { total_entries, to_recover } => {
                                progress(format!(
                                    "索引已解锁：共 {total_entries} 项，本次恢复 {to_recover} 项。\n正在解密，关闭窗口将安全取消并保留已完成部分…"
                                ));
                            }
                            RecoverEvent::EntryStarted { index, total, name } => {
                                progress(format!("[{index}/{total}] 正在解密：{name}"));
                            }
                            RecoverEvent::EntryFinished { index, total, name, ok, message } => {
                                if !ok {
                                    let reason = message.unwrap_or_else(|| "未知错误".to_string());
                                    progress(format!("[{index}/{total}] 失败：{name}\n{reason}"));
                                }
                            }
                            RecoverEvent::Finished { recovered, failed, skipped } => {
                                progress(format!(
                                    "处理结束：成功 {recovered} 项，失败 {failed} 项，跳过 {skipped} 项。正在写入恢复清单…"
                                ));
                            }
                        },
                    )
                    .map_err(|e| e.to_string())?;
                let manifest = std::path::Path::new(&out).join(cbx_recover::MANIFEST_FILE_NAME);
                if report.cancelled {
                    return Ok((
                        format!(
                            "已取消：已在条目边界停止，未继续处理剩余条目。\n已成功恢复 {} 项，失败 {} 项，跳过 {} 项。\n输出位置：{}\n恢复清单：{}\n\n已写出的文件是明文，请妥善保管，勿放入公共/云同步目录。",
                            report.recovered,
                            report.failed,
                            report.skipped,
                            out,
                            manifest.display()
                        ),
                        2usize,
                    ));
                }
                let msg = format!(
                    "成功解密并校验 {} 项{}。\n输出位置：{}\n恢复清单：{}\n\n解密出的文件是明文，请妥善保管，勿放入公共/云同步目录。",
                    report.recovered,
                    if report.skipped > 0 { format!("，跳过 {} 项", report.skipped) } else { String::new() },
                    out,
                    manifest.display()
                );
                if report.failed > 0 {
                    Ok((
                        format!(
                            "{msg}\n\n有 {} 项解密失败，详见恢复清单的 failures 字段；其余文件已成功恢复。\n{}",
                            report.failed,
                            report.failures.first().map(|f| format!("首个失败：{} — {}", f.file_name, f.reason)).unwrap_or_default()
                        ),
                        2usize,
                    ))
                } else {
                    Ok((msg, 0usize))
                }
            })();
            match result {
                Ok((msg, level)) => post_string(hwnd, WM_APP_DONE, level, msg),
                Err(e) => post_string(hwnd, WM_APP_DONE, 1, format!("解密失败：{e}")),
            }
            let _ = status_hwnd;
        });
    }

    unsafe extern "system" fn wnd_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        match msg {
            WM_COMMAND => {
                command(wparam);
                0
            }
            WM_APP_STATUS => {
                let text = Box::from_raw(lparam as *mut String);
                if let Some(h) = HANDLES.get() {
                    set_text(h.status, &text);
                }
                0
            }
            WM_APP_INSPECTED => {
                let result = Box::from_raw(lparam as *mut InspectResult);
                if let Some(h) = HANDLES.get().copied() {
                    set_busy(h, false);
                    set_text(h.summary, &result.text);
                    if result.hardware_bound {
                        SendMessageW(
                            h.recovery_chk as HWND,
                            BM_SETCHECK,
                            BST_CHECKED as WPARAM,
                            0,
                        );
                    }
                    if CLOSE_REQUESTED.swap(false, Ordering::SeqCst) {
                        // 校验线程已结束，此时销毁窗口不会留下后台 IO。
                        DestroyWindow(h.main as HWND);
                    }
                }
                0
            }
            WM_APP_DONE => {
                let text = Box::from_raw(lparam as *mut String);
                if let Some(h) = HANDLES.get().copied() {
                    set_busy(h, false);
                    set_text(h.status, &text);
                    if CLOSE_REQUESTED.swap(false, Ordering::SeqCst) {
                        // 工作线程已完成清理并写出恢复清单；现在销毁窗口并退出。
                        DestroyWindow(h.main as HWND);
                    } else {
                        let icon = match wparam {
                            0 => MB_ICONINFORMATION,
                            2 => MB_ICONWARNING,
                            _ => MB_ICONERROR,
                        };
                        message_box(h.main, &text, icon);
                    }
                }
                0
            }
            WM_CLOSE => {
                if BUSY.load(Ordering::SeqCst) {
                    // 忙碌时拦截关闭：请求工作线程在条目边界取消并收尾，
                    // 由 WM_APP_DONE / WM_APP_INSPECTED 在确认线程结束后销毁窗口。
                    if !CLOSE_REQUESTED.swap(true, Ordering::SeqCst) {
                        cancel_token().cancel();
                        if let Some(h) = HANDLES.get() {
                            set_text(
                                h.status,
                                "正在安全取消：当前文件处理完成后停止并写入恢复清单，随后自动关闭，请稍候…",
                            );
                        }
                    }
                    0
                } else {
                    DestroyWindow(hwnd);
                    0
                }
            }
            WM_DESTROY => {
                PostQuitMessage(0);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }

    fn create_control(
        parent: HWND,
        class: &str,
        text: &str,
        style: u32,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        id: usize,
    ) -> isize {
        let class_w = wide(class);
        let text_w = wide(text);
        let instance = unsafe { GetModuleHandleW(std::ptr::null()) };
        let hwnd = unsafe {
            CreateWindowExW(
                0,
                class_w.as_ptr(),
                text_w.as_ptr(),
                style | WS_CHILD | WS_VISIBLE,
                x,
                y,
                w,
                h,
                parent,
                id as *mut core::ffi::c_void,
                instance,
                std::ptr::null(),
            )
        };
        if !hwnd.is_null() {
            unsafe {
                let font = GetStockObject(DEFAULT_GUI_FONT as i32);
                SendMessageW(hwnd, WM_SETFONT, font as usize, 1);
            }
        }
        hwnd as isize
    }

    pub fn run_gui() -> i32 {
        unsafe {
            let instance = GetModuleHandleW(std::ptr::null());
            let class_name = wide("CipherShieldRecoverWindow");
            let wc = WNDCLASSEXW {
                cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
                style: 0,
                lpfnWndProc: Some(wnd_proc),
                cbClsExtra: 0,
                cbWndExtra: 0,
                hInstance: instance,
                hIcon: std::ptr::null_mut(),
                hCursor: LoadCursorW(std::ptr::null_mut(), IDC_ARROW),
                hbrBackground: (COLOR_WINDOW + 1) as usize as *mut core::ffi::c_void,
                lpszMenuName: std::ptr::null(),
                lpszClassName: class_name.as_ptr(),
                hIconSm: std::ptr::null_mut(),
            };
            RegisterClassExW(&wc);
            let title = wide(&format!("密盾备份解密工具  v{TOOL_VERSION}（独立离线版）"));
            let main = CreateWindowExW(
                0,
                class_name.as_ptr(),
                title.as_ptr(),
                WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_VISIBLE,
                CW_USEDEFAULT,
                CW_USEDEFAULT,
                840,
                640,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                instance,
                std::ptr::null(),
            );
            if main.is_null() {
                return 1;
            }
            let base_style = WS_TABSTOP;
            let font = GetStockObject(DEFAULT_GUI_FONT as i32);

            let title_lbl = create_control(
                main,
                "STATIC",
                "不依赖密盾 App / 原安装包 · 在本机离线解密 CBBX 整库备份",
                base_style,
                24,
                16,
                790,
                24,
                0,
            );
            let desc_lbl = create_control(
                main,
                "STATIC",
                "选择 X 号备份包 → 输入创建这份备份时的旧主密码（A 库密码）或恢复密钥 → 选择新文件夹 → 解密成可直接打开的普通文件。\n全程离线，不修改备份包，不上传任何数据。",
                base_style,
                24,
                46,
                790,
                44,
                0,
            );
            let lbl1 = create_control(main, "STATIC", "1. 备份包（.cbbx）", base_style, 24, 100, 500, 20, 0);
            let backup_edit = create_control(
                main,
                "EDIT",
                "",
                WS_BORDER | base_style | ES_AUTOHSCROLL as u32,
                24,
                122,
                640,
                26,
                ID_BACKUP_EDIT,
            );
            let backup_btn = create_control(
                main,
                "BUTTON",
                "选择备份包…",
                BS_PUSHBUTTON as u32 | base_style,
                676,
                119,
                136,
                32,
                ID_BACKUP_BTN,
            );
            let summary = create_control(main, "STATIC", "请选择整库备份包（.cbbx）以校验结构。", base_style, 24, 156, 790, 44, 0);
            let lbl2 = create_control(
                main,
                "STATIC",
                "2. 旧主密码（创建这份备份时 A 库的密码，不是现在新库 B 的密码）",
                base_style,
                24,
                208,
                600,
                20,
                0,
            );
            let secret_edit = create_control(
                main,
                "EDIT",
                "",
                WS_BORDER | base_style | ES_AUTOHSCROLL as u32 | ES_PASSWORD as u32,
                24,
                230,
                600,
                26,
                ID_SECRET_EDIT,
            );
            let recovery_chk = create_control(
                main,
                "BUTTON",
                "改用恢复密钥",
                BS_AUTOCHECKBOX as u32 | base_style,
                636,
                226,
                176,
                28,
                ID_RECOVERY_CHK,
            );
            let lbl3 = create_control(
                main,
                "STATIC",
                "3. 解密输出位置（必须是不存在的新文件夹，或空文件夹）",
                base_style,
                24,
                270,
                600,
                20,
                0,
            );
            let out_edit = create_control(
                main,
                "EDIT",
                "",
                WS_BORDER | base_style | ES_AUTOHSCROLL as u32,
                24,
                292,
                640,
                26,
                ID_OUT_EDIT,
            );
            let out_btn = create_control(
                main,
                "BUTTON",
                "选择文件夹…",
                BS_PUSHBUTTON as u32 | base_style,
                676,
                289,
                136,
                32,
                ID_OUT_BTN,
            );
            let start_btn = create_control(
                main,
                "BUTTON",
                "开始解密",
                BS_PUSHBUTTON as u32 | base_style,
                24,
                340,
                260,
                42,
                ID_START_BTN,
            );
            let status = create_control(
                main,
                "STATIC",
                "准备就绪。选择备份包后这里会显示校验结果和解密进度。",
                base_style,
                24,
                398,
                790,
                80,
                0,
            );
            let footer = create_control(
                main,
                "STATIC",
                "输出文件为明文：默认按类型放到「图片 / 视频 / 文件」子目录，回收站项目放到「回收站」子目录；\n完成后输出「恢复清单.json」，记录原文件名、相簿、收藏、备注与校验结果。请妥善保管恢复目录。",
                base_style,
                24,
                490,
                790,
                48,
                0,
            );
            let _ = (title_lbl, desc_lbl, lbl1, lbl2, lbl3, footer);
            let _ = font;

            let handles = Handles {
                main: main as isize,
                backup_edit,
                secret_edit,
                out_edit,
                summary,
                status,
                backup_btn,
                out_btn,
                recovery_chk,
                start_btn,
            };
            let _ = HANDLES.set(handles);
            ShowWindow(main, SW_SHOW);
            UpdateWindow(main);

            let mut msg = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
            0
        }
    }
}

#[cfg(windows)]
fn main() {
    std::process::exit(win::run_gui());
}

#[cfg(not(windows))]
fn main() {
    eprintln!("此图形界面仅支持 Windows；命令行工具 cbx-recover 可在其它平台使用。");
    std::process::exit(1);
}
