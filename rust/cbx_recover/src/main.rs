use std::io::{self, Write};
use std::path::PathBuf;
use std::process::ExitCode;

use cbx_recover::{
    fmt_bytes, format_listing, BackupPackage, ExtractOptions, RecoverError, RecoverEvent,
};

const HELP: &str = "\
密盾备份解密工具（CipherShield Recover）— 独立离线恢复 CBBX 整库备份

用法：
  cbx-recover inspect <备份.cbbx>
      校验备份结构与元数据，显示条目数、大小、是否为硬件解绑格式（无需密码）。

  cbx-recover list <备份.cbbx> [选项]
      解密索引并列出可恢复的条目（需要旧备份的主密码或恢复密钥）。

  cbx-recover decrypt <备份.cbbx> --out <新文件夹> [选项]
      解密所有原始文件到新文件夹（必须不存在或为空），并生成「恢复清单.json」。

认证选项（list / decrypt）：
  默认：从终端提示输入，不回显。
  --recovery-key    改用该备份的恢复密钥（而不是主密码）
  --secret-stdin    从标准输入读取一行作为口令/恢复密钥（供脚本调用）
  也可用环境变量 CBX_RECOVERY_SECRET 提供口令（注意本机环境安全）。

其它选项（decrypt）：
  --exclude-recycled  跳过回收站条目（默认全部恢复，回收站项目输出到「回收站」子目录）

安全说明：
  - 全程离线；备份包只读，不会被修改。
  - 输入的口令仅用于在内存中对备份的主密码槽/恢复密钥槽做 Argon2id + AES-GCM 验证。
  - 解密出的文件是明文，请只保存到你信任的位置，并妥善保管。
  - 硬件绑定格式（旧式 schema 2）的备份：主密码需要原手机硬件密钥，独立工具无法使用；
    若该备份保留了恢复密钥槽，可用 --recovery-key 解密。
";

struct ParsedArgs {
    command: String,
    backup: Option<PathBuf>,
    out: Option<PathBuf>,
    recovery_key: bool,
    secret_stdin: bool,
    exclude_recycled: bool,
    help: bool,
}

fn parse_args() -> Result<ParsedArgs, String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        return Ok(ParsedArgs {
            command: String::new(),
            backup: None,
            out: None,
            recovery_key: false,
            secret_stdin: false,
            exclude_recycled: false,
            help: true,
        });
    }
    let mut parsed = ParsedArgs {
        command: args[0].clone(),
        backup: None,
        out: None,
        recovery_key: false,
        secret_stdin: false,
        exclude_recycled: false,
        help: args[0] == "--help" || args[0] == "-h" || args[0] == "help",
    };
    let mut i = 1;
    while i < args.len() {
        let a = &args[i];
        match a.as_str() {
            "--help" | "-h" => parsed.help = true,
            "--recovery-key" => parsed.recovery_key = true,
            "--secret-stdin" => parsed.secret_stdin = true,
            "--exclude-recycled" => parsed.exclude_recycled = true,
            "--out" => {
                i += 1;
                if i >= args.len() {
                    return Err("--out 后面需要一个输出文件夹路径".into());
                }
                parsed.out = Some(PathBuf::from(&args[i]));
            }
            other if other.starts_with("--") => {
                return Err(format!("未知选项：{other}（用 --help 查看用法）"));
            }
            other => {
                if parsed.backup.is_none() {
                    parsed.backup = Some(PathBuf::from(other));
                } else {
                    return Err(format!("多余的参数：{other}"));
                }
            }
        }
        i += 1;
    }
    Ok(parsed)
}

fn read_secret_hidden(prompt: &str) -> Result<String, String> {
    print!("{prompt}");
    io::stdout().flush().ok();
    let mut line = String::new();

    #[cfg(windows)]
    {
        use windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE;
        use windows_sys::Win32::System::Console::{
            GetConsoleMode, GetStdHandle, SetConsoleMode, ENABLE_ECHO_INPUT, STD_INPUT_HANDLE,
        };
        let handle = unsafe { GetStdHandle(STD_INPUT_HANDLE) };
        let mut mode = 0u32;
        let is_console = handle != INVALID_HANDLE_VALUE
            && !handle.is_null()
            && unsafe { GetConsoleMode(handle, &mut mode) } != 0;
        if is_console {
            let new_mode = mode & !ENABLE_ECHO_INPUT;
            unsafe { SetConsoleMode(handle, new_mode) };
            let read_result = io::stdin().read_line(&mut line);
            unsafe { SetConsoleMode(handle, mode) };
            println!();
            read_result.map_err(|e| format!("读取输入失败：{e}"))?;
        } else {
            io::stdin()
                .read_line(&mut line)
                .map_err(|e| format!("读取输入失败：{e}"))?;
        }
    }
    #[cfg(not(windows))]
    {
        io::stdin()
            .read_line(&mut line)
            .map_err(|e| format!("读取输入失败：{e}"))?;
    }
    while line.ends_with('\n') || line.ends_with('\r') {
        line.pop();
    }
    Ok(line)
}

fn read_secret(use_recovery: bool, stdin_mode: bool) -> Result<String, String> {
    if stdin_mode {
        let mut line = String::new();
        io::stdin()
            .read_line(&mut line)
            .map_err(|e| format!("从标准输入读取口令失败：{e}"))?;
        while line.ends_with('\n') || line.ends_with('\r') {
            line.pop();
        }
        return Ok(line);
    }
    if let Ok(v) = std::env::var("CBX_RECOVERY_SECRET") {
        if !v.is_empty() {
            return Ok(v);
        }
    }
    read_secret_hidden(if use_recovery {
        "请输入这份备份创建时的恢复密钥（输入不回显）："
    } else {
        "请输入这份备份创建时的旧主密码（输入不回显）："
    })
}

fn print_summary(pkg: &BackupPackage, backup: &std::path::Path) {
    let s = pkg.summary();
    println!("备份包：{}", backup.display());
    println!("  结构校验：通过（CBBX v1）");
    println!(
        "  条目数：{}；数据总量：{}（{} 字节）；备份包大小：{}（{} 字节）",
        s.file_count,
        fmt_bytes(s.data_bytes),
        s.data_bytes,
        fmt_bytes(s.backup_bytes),
        s.backup_bytes
    );
    println!(
        "  元数据 schema：{}；{}",
        s.schema,
        if s.hardware_bound {
            "硬件绑定格式（主密码需要原机硬件密钥，本工具仅能尝试恢复密钥）"
        } else {
            "硬件解绑格式（可用备份创建时的主密码或恢复密钥解密）"
        }
    );
    println!(
        "  恢复密钥槽：{}",
        if s.has_recovery_slot {
            "有（可用恢复密钥解密）"
        } else {
            "无"
        }
    );
    println!(
        "  备份 KDF：Argon2id · {} KiB（{:.0} MiB）· t={} · p={}",
        s.kdf_m_kib,
        s.kdf_m_kib as f64 / 1024.0,
        s.kdf_t,
        s.kdf_p
    );
}

fn run() -> Result<(), String> {
    let args = parse_args()?;
    if args.help {
        println!("{HELP}");
        return Ok(());
    }
    match args.command.as_str() {
        "inspect" | "list" | "decrypt" => {}
        other => return Err(format!("未知命令：{other}（可用：inspect / list / decrypt；--help 查看帮助）")),
    }
    let backup_path = args
        .backup
        .clone()
        .ok_or_else(|| "缺少备份包路径（.cbbx）".to_string())?;
    if !backup_path.is_file() {
        return Err(format!("找不到备份包：{}", backup_path.display()));
    }
    let pkg = BackupPackage::open(&backup_path).map_err(|e| e.to_string())?;

    if args.command == "inspect" {
        print_summary(&pkg, &backup_path);
        return Ok(());
    }

    let secret = read_secret(args.recovery_key, args.secret_stdin)?;
    if secret.is_empty() {
        return Err("未输入口令/恢复密钥".into());
    }
    let vmk = if args.recovery_key {
        pkg.unlock_recovery(&secret)
            .map_err(|e| e.to_string())?
    } else {
        pkg.unlock_password(&secret)
            .map_err(|e| e.to_string())?
    };
    let listing = pkg.list(&vmk).map_err(|e| e.to_string())?;

    if args.command == "list" {
        print_summary(&pkg, &backup_path);
        println!("  解锁：成功（备份可用）");
        print!("{}", format_listing(&listing));
        return Ok(());
    }

    let out_dir = args
        .out
        .clone()
        .ok_or_else(|| "decrypt 需要 --out <新文件夹>".to_string())?;
    let options = ExtractOptions {
        include_recycled: !args.exclude_recycled,
    };
    println!("备份包：{}", backup_path.display());
    println!("输出到：{}", out_dir.display());
    let mut last_line_open = false;
    let report = pkg
        .decrypt_to(&vmk, &out_dir, &options, &mut |ev| match ev {
            RecoverEvent::Started {
                total_entries,
                to_recover,
            } => {
                println!("开始解密：索引共 {total_entries} 项，本次处理 {to_recover} 项");
            }
            RecoverEvent::EntryStarted { index, total, name } => {
                print!("  [{index}/{total}] 正在解密 {name} ... ");
                io::stdout().flush().ok();
                last_line_open = true;
            }
            RecoverEvent::EntryFinished {
                ok,
                message,
                ..
            } => {
                if last_line_open {
                    if ok {
                        match message {
                            Some(m) => println!("{m}"),
                            None => println!("完成（已校验 SHA-256）"),
                        }
                    } else {
                        println!("失败");
                        if let Some(m) = message {
                            println!("        原因：{m}");
                        }
                    }
                    last_line_open = false;
                }
            }
            RecoverEvent::Finished {
                recovered,
                failed,
                skipped,
            } => {
                println!(
                    "本次解密结束：成功 {recovered} 项，失败 {failed} 项，跳过 {skipped} 项"
                );
            }
        })
        .map_err(|e| e.to_string())?;

    println!(
        "恢复清单：{}",
        out_dir.join(cbx_recover::MANIFEST_FILE_NAME).display()
    );
    println!("明文文件已写入：{}（请妥善保管，勿放入公共/云同步目录）", out_dir.display());
    if report.failed > 0 {
        return Err(format!(
            "有 {} 项解密失败（详见「恢复清单.json」中的 failures）；其余 {} 项已成功恢复。",
            report.failed, report.recovered
        ));
    }
    Ok(())
}

fn main() -> ExitCode {
    #[cfg(windows)]
    {
        // Best-effort UTF-8 console output so Chinese progress/error text renders correctly.
        unsafe {
            windows_sys::Win32::System::Console::SetConsoleOutputCP(65001);
        }
    }
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            let _ = writeln!(io::stderr(), "错误：{e}");
            ExitCode::from(1)
        }
    }
}

// Keep RecoverError in scope for documentation paths and future variants.
#[allow(dead_code)]
fn _error_is_display(e: RecoverError) -> String {
    e.to_string()
}
