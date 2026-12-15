//! Interactive SSH / mosh detection for the titlebar `SSH` pill.
//!
//! `/proc/<pid>` is walked breadth-first up to depth 4 checking that any
//! `ssh` / `slogin` / `mosh-client` descendant is attached to this tab's PTY
//! and is genuinely interactive (filters transport parents such as `git*`,
//! `rsync`, `scp`, `sftp`, `sshfs`, `rclone`, `ansible*`, non-interactive SSH
//! flags/tokens, and local-hostname window titles).

use std::collections::{HashSet, VecDeque};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;

const SSH_TRANSPORT_PARENTS: &[&str] = &[
    "git",
    "git-fetch",
    "git-pull",
    "git-push",
    "git-clone",
    "git-submodule",
    "git-remote-ssh",
    "rsync",
    "scp",
    "sftp",
    "sshfs",
    "rclone",
    "ansible",
    "ansible-playbook",
];

const SSH_NONINTERACTIVE_FLAGS: &[&str] = &["-T", "-N", "-O", "-W", "-s", "-n", "-f"];

const SSH_NONINTERACTIVE_TOKENS: &[&str] = &[
    "git-upload-pack",
    "git-receive-pack",
    "git-upload-archive",
    "sftp-server",
    "[mux]",
];

const SSH_OPTIONS_WITH_ARG_PREFIXES: &[&str] = &[
    "-o", "-i", "-p", "-l", "-F", "-J", "-L", "-R", "-D", "-S", "-c", "-m", "-b", "-B", "-E", "-I",
    "-Q", "-w",
];

fn hostname() -> String {
    let mut buf = [0u8; 256];
    let rc = unsafe {
        libc::gethostname(
            buf.as_mut_ptr() as *mut libc::c_char,
            buf.len() as libc::size_t,
        )
    };
    if rc != 0 {
        return String::new();
    }
    let len = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    String::from_utf8_lossy(&buf[..len]).trim().to_string()
}

fn local_hosts() -> &'static HashSet<String> {
    static HOSTS: OnceLock<HashSet<String>> = OnceLock::new();
    HOSTS.get_or_init(|| {
        let mut hosts = HashSet::new();
        hosts.insert("localhost".to_string());
        hosts.insert("localhost.localdomain".to_string());
        let host = hostname().to_lowercase();
        hosts.insert(host.clone());
        let first = host.split('.').next().unwrap_or("").to_string();
        hosts.insert(first);
        hosts
    })
}

fn is_transport_parent(comm: &str) -> bool {
    SSH_TRANSPORT_PARENTS.contains(&comm) || comm.starts_with("git")
}

fn read_proc_tty_in(root: &Path, pid: i32, fd: i32) -> String {
    let link = root.join(pid.to_string()).join("fd").join(fd.to_string());
    match fs::read_link(&link) {
        Ok(target) => target.to_string_lossy().into_owned(),
        Err(_) => String::new(),
    }
}

/// Whether `args` contains a non-interactive SSH option or combined short flags.
pub fn has_noninteractive_ssh_flag(args: &[String]) -> bool {
    for arg in args {
        if arg == "--" {
            break;
        }
        if SSH_NONINTERACTIVE_FLAGS.contains(&arg.as_str()) {
            return true;
        }
        if arg.starts_with('-')
            && !arg.starts_with("--")
            && arg.len() > 2
            && !SSH_OPTIONS_WITH_ARG_PREFIXES
                .iter()
                .any(|prefix| arg.starts_with(prefix))
            && arg[1..]
                .chars()
                .any(|ch| matches!(ch, 'T' | 'N' | 'O' | 'W' | 's' | 'n' | 'f'))
        {
            return true;
        }
    }
    false
}

fn is_interactive_ssh_proc_in(
    root: &Path,
    pid: i32,
    shell_tty: &str,
    parent_comm: &str,
) -> bool {
    if is_transport_parent(parent_comm) {
        return false;
    }

    // Non-interactive transport ssh (git pull/push/fetch, rsync, scp, tunnels,
    // mux) binds stdin/stdout to pipes, sockets, or /dev/null rather than the
    // tab's PTY.
    let fd0 = read_proc_tty_in(root, pid, 0);
    let fd1 = read_proc_tty_in(root, pid, 1);
    if !(fd0.starts_with("/dev/pts/") && fd1.starts_with("/dev/pts/")) {
        return false;
    }
    if shell_tty.starts_with("/dev/pts/") && (fd0 != shell_tty || fd1 != shell_tty) {
        return false;
    }

    let cmdline_path = root.join(pid.to_string()).join("cmdline");
    let argv: Vec<String> = match fs::read(&cmdline_path) {
        Ok(raw) => raw
            .split(|b| *b == 0)
            .filter(|part| !part.is_empty())
            .map(|part| String::from_utf8_lossy(part).into_owned())
            .collect(),
        Err(_) => Vec::new(),
    };

    if !argv.is_empty() {
        let joined = argv.join(" ").to_lowercase();
        if SSH_NONINTERACTIVE_TOKENS
            .iter()
            .any(|token| joined.contains(token))
        {
            return false;
        }
        if has_noninteractive_ssh_flag(&argv[1..]) {
            return false;
        }
    }

    true
}

fn has_ssh_descendant_in(root: &Path, pid: i32, max_depth: usize) -> bool {
    if pid <= 0 {
        return false;
    }
    let shell_tty = read_proc_tty_in(root, pid, 0);
    let mut queue: VecDeque<(i32, usize, String)> = VecDeque::new();
    queue.push_back((pid, 0, String::new()));
    let mut seen: HashSet<i32> = HashSet::new();
    seen.insert(pid);

    while let Some((cur, depth, parent_comm)) = queue.pop_front() {
        let comm_path = root.join(cur.to_string()).join("comm");
        let comm = match fs::read(&comm_path) {
            Ok(bytes) => String::from_utf8_lossy(&bytes).trim().to_lowercase(),
            Err(_) => continue,
        };
        if comm == "ssh" || comm == "slogin" || comm == "mosh-client" {
            if is_interactive_ssh_proc_in(root, cur, &shell_tty, &parent_comm) {
                return true;
            }
            continue;
        }
        // Never descend into non-interactive transport wrappers.
        if depth > 0 && is_transport_parent(&comm) {
            continue;
        }
        if depth >= max_depth {
            continue;
        }
        let task_dir = root.join(cur.to_string()).join("task");
        let entries = match fs::read_dir(&task_dir) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let children_file = entry.path().join("children");
            let raw = match fs::read(&children_file) {
                Ok(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
                Err(_) => continue,
            };
            for tok in raw.split_whitespace() {
                if !tok.is_empty() && tok.chars().all(|c| c.is_ascii_digit()) {
                    if let Ok(cpid) = tok.parse::<i32>() {
                        if seen.insert(cpid) {
                            queue.push_back((cpid, depth + 1, comm.clone()));
                        }
                    }
                }
            }
        }
    }
    false
}

/// Check whether `pid` or a shallow descendant (depth <= 4) is an interactive
/// ssh/mosh client.
pub fn has_ssh_descendant(pid: i32) -> bool {
    has_ssh_descendant_in(Path::new("/proc"), pid, 4)
}

fn is_host_char(b: u8) -> bool {
    b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-')
}

fn title_user_host(title_lower: &str) -> Option<&str> {
    let at = title_lower.find('@')?;
    let local = &title_lower[..at];
    if local.is_empty() || !local.bytes().all(is_host_char) {
        return None;
    }
    let rest = &title_lower[at + 1..];
    let colon = rest.find(':')?;
    let host = &rest[..colon];
    if host.is_empty() || !host.bytes().all(is_host_char) {
        return None;
    }
    Some(host)
}

/// Classify a terminal window title as an interactive SSH session, honoring
/// `hosts` (local hostnames that must not count as remote SSH targets).
pub fn is_ssh_title_with_hosts(title: &str, hosts: &HashSet<String>) -> bool {
    let raw = title.trim();
    let lower = raw.to_lowercase();
    if lower == "ssh" {
        return true;
    }
    if lower.starts_with("ssh ") {
        if SSH_NONINTERACTIVE_TOKENS
            .iter()
            .any(|token| lower.contains(token))
        {
            return false;
        }
        let args: Vec<String> = raw
            .split_whitespace()
            .skip(1)
            .map(|s| s.to_string())
            .collect();
        if has_noninteractive_ssh_flag(&args) {
            return false;
        }
        return true;
    }
    if let Some(host) = title_user_host(&lower) {
        if !host.is_empty() && !hosts.contains(host) {
            return true;
        }
    }
    false
}

/// Classify a terminal window title as an interactive SSH session.
pub fn is_ssh_title(title: &str) -> bool {
    is_ssh_title_with_hosts(title, local_hosts())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static SEQ: AtomicU64 = AtomicU64::new(0);

    fn args(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn noninteractive_ssh_flags_are_detected() {
        assert!(!has_noninteractive_ssh_flag(&args(&["-p", "22", "host"])));
        assert!(!has_noninteractive_ssh_flag(&args(&[
            "-l", "user", "-i", "key", "host"
        ])));
        assert!(!has_noninteractive_ssh_flag(&args(&["-o", "ProxyCommand=x"])));
        assert!(!has_noninteractive_ssh_flag(&args(&["-oProxyCommand=x"])));
        assert!(!has_noninteractive_ssh_flag(&args(&["-tt"])));
        assert!(!has_noninteractive_ssh_flag(&args(&["--", "-T", "-N"])));

        for flag in ["-T", "-N", "-O", "-W", "-s", "-n", "-f"] {
            assert!(
                has_noninteractive_ssh_flag(&args(&[flag, "host"])),
                "expected {flag} to be non-interactive"
            );
        }
        assert!(has_noninteractive_ssh_flag(&args(&["-TN"])));
        assert!(has_noninteractive_ssh_flag(&args(&["-tn"])));
        assert!(has_noninteractive_ssh_flag(&args(&["-vT"])));
    }

    #[test]
    fn ssh_titles_filter_flags_tokens_and_local_hosts() {
        let hosts: HashSet<String> = ["localhost", "workstation"]
            .iter()
            .map(|s| s.to_string())
            .collect();

        assert!(is_ssh_title_with_hosts("ssh", &hosts));
        assert!(is_ssh_title_with_hosts("  ssh  ", &hosts));
        assert!(is_ssh_title_with_hosts("ssh host.example", &hosts));
        assert!(is_ssh_title_with_hosts("ssh user@github.com", &hosts));
        assert!(is_ssh_title_with_hosts("ssh -o ServerAliveInterval=5 host", &hosts));
        assert!(is_ssh_title_with_hosts("ssh git@github.com", &hosts));
        assert!(is_ssh_title_with_hosts("user@github.com: repo", &hosts));
        assert!(is_ssh_title_with_hosts("git@gitlab.example.com:org/proj", &hosts));

        assert!(!is_ssh_title_with_hosts("ssh -T git@github.com", &hosts));
        assert!(!is_ssh_title_with_hosts("ssh -N host", &hosts));
        assert!(!is_ssh_title_with_hosts("ssh -W host:22", &hosts));
        assert!(!is_ssh_title_with_hosts("ssh host git-upload-pack", &hosts));
        assert!(!is_ssh_title_with_hosts("ssh: [mux]", &hosts));
        assert!(!is_ssh_title_with_hosts("user@localhost: ~", &hosts));
        assert!(!is_ssh_title_with_hosts("user@workstation: ~", &hosts));
        assert!(!is_ssh_title_with_hosts("alacritty", &hosts));
        assert!(!is_ssh_title_with_hosts("ssh -s host", &hosts));
        assert!(is_ssh_title_with_hosts("ssh -l user host", &hosts));
        assert!(!is_ssh_title_with_hosts("user@localhost: repo", &hosts));
    }

    #[test]
    fn title_user_host_parser_matches_reference_regex() {
        assert_eq!(title_user_host("user@host:path"), Some("host"));
        assert_eq!(title_user_host("user@host"), None);
        assert_eq!(title_user_host("@host:path"), None);
        assert_eq!(title_user_host("user@:path"), None);
        assert_eq!(title_user_host("user@host:path"), Some("host"));
        assert_eq!(title_user_host("us er@host:path"), None);
        assert_eq!(title_user_host("user@ho st:path"), None);
    }

    #[test]
    fn proc_bfs_detects_only_interactive_pty_ssh() {
        let root: PathBuf = std::env::temp_dir().join(format!(
            "clarity-term-ssh-{}-{}",
            std::process::id(),
            SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("100/fd")).unwrap();
        fs::create_dir_all(root.join("100/task/100")).unwrap();
        fs::create_dir_all(root.join("101/fd")).unwrap();
        fs::create_dir_all(root.join("102/fd")).unwrap();
        symlink("/dev/pts/7", root.join("100/fd/0")).unwrap();
        fs::write(root.join("100/comm"), "bash\n").unwrap();
        fs::write(root.join("100/task/100/children"), "101 102\n").unwrap();

        // Interactive ssh on the tab PTY.
        fs::write(root.join("101/comm"), "ssh\n").unwrap();
        symlink("/dev/pts/7", root.join("101/fd/0")).unwrap();
        symlink("/dev/pts/7", root.join("101/fd/1")).unwrap();
        fs::write(root.join("101/cmdline"), b"ssh\0user@example.com\0").unwrap();

        // Non-interactive git transport ssh (pipes, plus git-upload-pack token).
        fs::write(root.join("102/comm"), "ssh\n").unwrap();
        symlink("pipe:[1234]", root.join("102/fd/0")).unwrap();
        symlink("pipe:[1234]", root.join("102/fd/1")).unwrap();
        fs::write(root.join("102/cmdline"), b"ssh\0-T\0git@github.com\0").unwrap();

        assert!(has_ssh_descendant_in(&root, 100, 4));

        // Make the interactive ssh non-interactive via flag -> no longer detected.
        fs::write(root.join("101/cmdline"), b"ssh\0-N\0user@example.com\0").unwrap();
        assert!(!has_ssh_descendant_in(&root, 100, 4));

        // Restore interactive cmdline but attach a different PTY -> filtered.
        fs::write(root.join("101/cmdline"), b"ssh\0user@example.com\0").unwrap();
        let _ = fs::remove_file(root.join("101/fd/1"));
        symlink("/dev/pts/9", root.join("101/fd/1")).unwrap();
        assert!(!has_ssh_descendant_in(&root, 100, 4));

        let _ = fs::remove_dir_all(&root);
    }
}
