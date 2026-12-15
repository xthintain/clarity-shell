//! Safe subprocess and child-process lifecycle utilities.

use std::ffi::{CString, OsStr};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStderr, ChildStdout, Command, ExitStatus, Stdio};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

#[cfg(unix)]
use std::os::unix::ffi::OsStrExt;
#[cfg(unix)]
use std::os::unix::fs::PermissionsExt;
#[cfg(unix)]
use std::os::unix::process::{CommandExt, ExitStatusExt};

/// Result of a timeout-bounded command execution.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CmdResult {
    /// Exit status code. `127` = command not found, `124` = timeout, and
    /// `-signal` when terminated by a signal (mirroring Python `subprocess`).
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
}

impl CmdResult {
    pub fn success(&self) -> bool {
        !self.timed_out && self.code == 0
    }

    pub fn ok(&self) -> bool {
        self.success()
    }
}

fn join_output(handle: Option<JoinHandle<Vec<u8>>>) -> String {
    let bytes = handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();
    String::from_utf8_lossy(&bytes).into_owned()
}

/// Kill the direct child and (on Unix) its entire process group.
fn kill_process_tree(child: &mut Child) {
    #[cfg(unix)]
    {
        let pid = child.id() as libc::pid_t;
        if pid > 0 {
            unsafe {
                libc::kill(-pid, libc::SIGKILL);
            }
        }
    }
    let _ = child.kill();
}

fn spawn_failure(cmd: &Command, err: &io::Error) -> CmdResult {
    let program = cmd.get_program().to_string_lossy();
    if err.kind() == io::ErrorKind::NotFound {
        CmdResult {
            code: 127,
            stdout: String::new(),
            stderr: format!("command not found: {program}"),
            timed_out: false,
        }
    } else {
        CmdResult {
            code: 126,
            stdout: String::new(),
            stderr: format!("failed to execute {program}: {err}"),
            timed_out: false,
        }
    }
}

/// Execute a prepared `Command` with a deadline, draining stdout/stderr on
/// helper threads so large output can never deadlock on pipe buffers.
fn run_command_timeout(
    mut cmd: Command,
    timeout_ms: u64,
    stdin_data: Option<&[u8]>,
) -> CmdResult {
    if stdin_data.is_some() {
        cmd.stdin(Stdio::piped());
    } else {
        cmd.stdin(Stdio::null());
    }
    cmd.stdout(Stdio::piped()).stderr(Stdio::piped());

    // Put the child in its own process group so any grandchildren it spawns
    // can be killed together with it on timeout.
    #[cfg(unix)]
    unsafe {
        cmd.pre_exec(|| {
            if libc::setpgid(0, 0) != 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        });
    }

    let mut child = match cmd.spawn() {
        Ok(child) => child,
        Err(err) => return spawn_failure(&cmd, &err),
    };

    let stdin_thread = if let Some(data) = stdin_data {
        let mut stdin = child.stdin.take();
        let data = data.to_vec();
        Some(thread::spawn(move || {
            if let Some(pipe) = stdin.as_mut() {
                let _ = pipe.write_all(&data);
                let _ = pipe.flush();
            }
            // `stdin` is dropped here, closing the pipe and signalling EOF.
        }))
    } else {
        None
    };

    let stdout_thread = child.stdout.take().map(|mut pipe| {
        thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = pipe.read_to_end(&mut buf);
            buf
        })
    });
    let stderr_thread = child.stderr.take().map(|mut pipe| {
        thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = pipe.read_to_end(&mut buf);
            buf
        })
    });

    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    let mut timed_out = false;
    let mut wait_error: Option<io::Error> = None;
    let status: Option<ExitStatus>;

    loop {
        match child.try_wait() {
            Ok(Some(st)) => {
                status = Some(st);
                break;
            }
            Ok(None) => {
                if Instant::now() >= deadline {
                    timed_out = true;
                    kill_process_tree(&mut child);
                    let _ = child.wait();
                    status = None;
                    break;
                }
                thread::sleep(Duration::from_millis(5));
            }
            Err(err) => {
                wait_error = Some(err);
                kill_process_tree(&mut child);
                let _ = child.wait();
                status = None;
                break;
            }
        }
    }

    // On timeout (or wait error) leaked grandchildren may still hold the
    // stdout/stderr pipes open; joining the reader threads could block
    // forever, so only drain them on the normal exit path.
    if timed_out || wait_error.is_some() {
        if let Some(handle) = stdin_thread {
            drop(handle);
        }
        drop(stdout_thread);
        drop(stderr_thread);
        if let Some(err) = wait_error {
            return CmdResult {
                code: 1,
                stdout: String::new(),
                stderr: format!("failed while waiting for child: {err}"),
                timed_out: false,
            };
        }
        return CmdResult {
            code: 124,
            stdout: String::new(),
            stderr: "timeout".to_string(),
            timed_out: true,
        };
    }

    if let Some(handle) = stdin_thread {
        let _ = handle.join();
    }
    let stdout = join_output(stdout_thread);
    let stderr = join_output(stderr_thread);

    let code = match status {
        Some(st) => st.code().unwrap_or_else(|| {
            #[cfg(unix)]
            {
                -st.signal().unwrap_or(0)
            }
            #[cfg(not(unix))]
            {
                1
            }
        }),
        None => 1,
    };

    CmdResult {
        code,
        stdout,
        stderr,
        timed_out: false,
    }
}

/// Run `argv` with a timeout (`timeout_ms`), capturing stdout/stderr and
/// optionally feeding `stdin_data`.
pub fn run_cmd_timeout<S: AsRef<OsStr>>(
    argv: &[S],
    timeout_ms: u64,
    stdin_data: Option<&[u8]>,
) -> CmdResult {
    let Some((program, args)) = argv.split_first() else {
        return CmdResult {
            code: 127,
            stdout: String::new(),
            stderr: "empty command".to_string(),
            timed_out: false,
        };
    };
    let mut cmd = Command::new(program);
    cmd.args(args);
    run_command_timeout(cmd, timeout_ms, stdin_data)
}

/// Run `argv` with additional environment variables and a timeout.
pub fn run_cmd_env_timeout<S, K, V>(
    argv: &[S],
    extra_env: &[(K, V)],
    timeout_ms: u64,
    stdin_data: Option<&[u8]>,
) -> CmdResult
where
    S: AsRef<OsStr>,
    K: AsRef<OsStr>,
    V: AsRef<OsStr>,
{
    let Some((program, args)) = argv.split_first() else {
        return CmdResult {
            code: 127,
            stdout: String::new(),
            stderr: "empty command".to_string(),
            timed_out: false,
        };
    };
    let mut cmd = Command::new(program);
    cmd.args(args);
    for (key, value) in extra_env {
        cmd.env(key, value);
    }
    run_command_timeout(cmd, timeout_ms, stdin_data)
}

/// Run a Python helper script (`Command::new("python3")`) with a timeout and
/// parse its stdout as JSON.
///
/// A stack overflow / re-exec fork bomb is impossible because the helper is
/// always launched via `python3`, never via the current executable.
pub fn run_python_helper_json<P, A>(
    helper_path: P,
    args: &[A],
    timeout_ms: u64,
) -> Result<serde_json::Value, String>
where
    P: AsRef<OsStr>,
    A: AsRef<OsStr>,
{
    let mut cmd = Command::new("python3");
    cmd.arg(helper_path.as_ref());
    for arg in args {
        cmd.arg(arg.as_ref());
    }
    let result = run_command_timeout(cmd, timeout_ms, None);
    if result.timed_out {
        return Err("helper timed out".to_string());
    }
    if !result.stdout.trim().is_empty() {
        match serde_json::from_str(&result.stdout) {
            Ok(value) => return Ok(value),
            Err(parse_err) => {
                if result.code != 0 {
                    let stderr = result.stderr.trim();
                    return Err(if stderr.is_empty() {
                        format!("helper exited with code {}", result.code)
                    } else {
                        stderr.to_string()
                    });
                }
                return Err(format!("invalid helper JSON: {parse_err}"));
            }
        }
    }
    if result.code != 0 {
        let stderr = result.stderr.trim();
        return Err(if stderr.is_empty() {
            format!("helper exited with code {}", result.code)
        } else {
            stderr.to_string()
        });
    }
    serde_json::from_str(&result.stdout).map_err(|err| format!("invalid helper JSON: {err}"))
}

/// Helper trait allowing [`ManagedChild::spawn`] to accept either an owned
/// `Command` or a `&mut Command`.
pub trait IntoCommandRef {
    fn command_mut(&mut self) -> &mut Command;
}

impl IntoCommandRef for Command {
    fn command_mut(&mut self) -> &mut Command {
        self
    }
}

impl IntoCommandRef for &mut Command {
    fn command_mut(&mut self) -> &mut Command {
        &mut **self
    }
}

/// RAII child process wrapper.
///
/// * Sets `PR_SET_PDEATHSIG(SIGTERM)` via `pre_exec` on Linux so the child is
///   terminated if the parent dies unexpectedly.
/// * `kill_and_wait()` sends `SIGKILL` and reaps the child.
/// * `Drop` always calls `kill_and_wait()`, preventing leaked `parecord` /
///   `pactl subscribe` processes.
pub struct ManagedChild {
    child: Option<Child>,
}

impl ManagedChild {
    /// Spawn a child from a `Command` (accepts both owned `Command` and
    /// `&mut Command`), installing `PR_SET_PDEATHSIG(SIGTERM)`.
    pub fn spawn<C: IntoCommandRef>(mut cmd: C) -> io::Result<Self> {
        let cmd = cmd.command_mut();
        #[cfg(target_os = "linux")]
        unsafe {
            cmd.pre_exec(|| {
                let rc = libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                if rc != 0 {
                    return Err(io::Error::last_os_error());
                }
                Ok(())
            });
        }
        let child = cmd.spawn()?;
        Ok(Self { child: Some(child) })
    }

    pub fn id(&self) -> Option<u32> {
        self.child.as_ref().map(Child::id)
    }

    pub fn child(&self) -> Option<&Child> {
        self.child.as_ref()
    }

    pub fn child_mut(&mut self) -> Option<&mut Child> {
        self.child.as_mut()
    }

    pub fn take_stdout(&mut self) -> Option<ChildStdout> {
        self.child.as_mut()?.stdout.take()
    }

    pub fn take_stderr(&mut self) -> Option<ChildStderr> {
        self.child.as_mut()?.stderr.take()
    }

    pub fn try_wait(&mut self) -> io::Result<Option<ExitStatus>> {
        match self.child.as_mut() {
            Some(child) => child.try_wait(),
            None => Ok(None),
        }
    }

    /// Terminate and reap the child (safe to call multiple times).
    pub fn kill_and_wait(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

impl Drop for ManagedChild {
    fn drop(&mut self) {
        self.kill_and_wait();
    }
}

fn is_executable_file(path: &Path) -> bool {
    match std::fs::metadata(path) {
        Ok(meta) => {
            if !meta.is_file() {
                return false;
            }
            #[cfg(unix)]
            {
                meta.permissions().mode() & 0o111 != 0
            }
            #[cfg(not(unix))]
            {
                true
            }
        }
        Err(_) => false,
    }
}

/// Locate an executable on `PATH` (or test a path containing `/`).
pub fn which<S: AsRef<OsStr>>(exe: S) -> Option<PathBuf> {
    let exe = exe.as_ref();
    if exe.is_empty() {
        return None;
    }
    #[cfg(unix)]
    let has_slash = exe.as_bytes().contains(&b'/');
    #[cfg(not(unix))]
    let has_slash = Path::new(exe).components().count() > 1;

    if has_slash {
        let path = PathBuf::from(exe);
        return is_executable_file(&path).then_some(path);
    }

    let path_var = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&path_var) {
        let candidate = dir.join(exe);
        if is_executable_file(&candidate) {
            return Some(candidate);
        }
    }
    None
}

fn cstring_from_os(value: &OsStr) -> io::Result<CString> {
    CString::new(value.as_bytes())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "argument contains NUL byte"))
}

fn resolve_detached_program(program: &OsStr) -> io::Result<PathBuf> {
    #[cfg(unix)]
    let has_slash = program.as_bytes().contains(&b'/');
    #[cfg(not(unix))]
    let has_slash = Path::new(program).components().count() > 1;

    if has_slash {
        Ok(PathBuf::from(program))
    } else {
        which(program).ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::NotFound,
                format!("command not found: {}", program.to_string_lossy()),
            )
        })
    }
}

/// Launch a fully detached background process.
///
/// Uses the classic double-fork + `setsid()` sequence: the intermediate child
/// exits immediately and is reaped by `waitpid`, while the grandchild is
/// reparented to init/subreaper, so the grandchild can never become a
/// `<defunct>` zombie of this process. Stdio is redirected to `/dev/null`.
///
/// `cwd` may be `None` to inherit the current working directory.
pub fn spawn_detached<S: AsRef<OsStr>>(argv: &[S], cwd: Option<&Path>) -> io::Result<()> {
    if argv.is_empty() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "empty command",
        ));
    }

    let program = argv[0].as_ref();
    let exe_path = resolve_detached_program(program)?;
    let exe_c = cstring_from_os(exe_path.as_os_str())?;

    let mut arg_cstrings = Vec::with_capacity(argv.len());
    for arg in argv {
        arg_cstrings.push(cstring_from_os(arg.as_ref())?);
    }
    let mut argv_ptrs: Vec<*const libc::c_char> =
        arg_cstrings.iter().map(|arg| arg.as_ptr()).collect();
    argv_ptrs.push(std::ptr::null());

    let cwd_c = match cwd {
        Some(path) => Some(cstring_from_os(path.as_os_str())?),
        None => None,
    };

    let devnull_fd = unsafe { libc::open(c"/dev/null".as_ptr(), libc::O_RDWR) };
    if devnull_fd < 0 {
        return Err(io::Error::last_os_error());
    }

    // SAFETY: between fork and exec the child only invokes async-signal-safe
    // libc calls (`setsid`, `fork`, `dup2`, `close`, `chdir`, `execv`,
    // `_exit`) and reads pre-allocated pointers; no allocation or locks occur.
    let first = unsafe { libc::fork() };
    if first < 0 {
        let err = io::Error::last_os_error();
        unsafe { libc::close(devnull_fd) };
        return Err(err);
    }

    if first == 0 {
        unsafe {
            if libc::setsid() < 0 {
                libc::_exit(126);
            }
            let second = libc::fork();
            if second < 0 {
                libc::_exit(126);
            }
            if second > 0 {
                // Intermediate child: exit so the grandchild is reparented.
                libc::_exit(0);
            }
            // Grandchild.
            libc::dup2(devnull_fd, libc::STDIN_FILENO);
            libc::dup2(devnull_fd, libc::STDOUT_FILENO);
            libc::dup2(devnull_fd, libc::STDERR_FILENO);
            if devnull_fd > libc::STDERR_FILENO {
                libc::close(devnull_fd);
            }
            if let Some(ref dir) = cwd_c {
                if libc::chdir(dir.as_ptr()) != 0 {
                    libc::_exit(126);
                }
            }
            libc::execv(exe_c.as_ptr(), argv_ptrs.as_ptr());
            libc::_exit(127);
        }
    }

    // Parent: close our copy of /dev/null and reap the intermediate child.
    unsafe { libc::close(devnull_fd) };
    let mut status: libc::c_int = 0;
    loop {
        let waited = unsafe { libc::waitpid(first, &mut status, 0) };
        if waited == -1 {
            let err = io::Error::last_os_error();
            if err.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err);
        }
        break;
    }

    #[cfg(unix)]
    {
        if libc::WIFEXITED(status) && libc::WEXITSTATUS(status) == 126 {
            return Err(io::Error::other("failed to detach process"));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::sync::Mutex;

    // All process-spawning tests are serialized so zero-zombie assertions are
    // not disturbed by another test's live child.
    static PROC_TEST_LOCK: Mutex<()> = Mutex::new(());
    static TEST_SEQ: AtomicU64 = AtomicU64::new(0);

    fn unique_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "clarity-common-proc-{tag}-{}-{}",
            std::process::id(),
            TEST_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn assert_no_direct_children() {
        let mut status = 0;
        let rc = unsafe { libc::waitpid(-1, &mut status, libc::WNOHANG) };
        assert_eq!(
            rc, -1,
            "expected no unreaped direct children (waitpid returned {rc})"
        );
        assert_eq!(
            io::Error::last_os_error().raw_os_error(),
            Some(libc::ECHILD)
        );
    }

    #[test]
    fn which_finds_shell_and_rejects_missing() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let sh = which("sh").expect("sh should be on PATH");
        assert!(sh.is_absolute());
        assert!(sh.exists());
        assert!(which("clarity-definitely-missing-binary-xyz").is_none());
        assert!(which("/bin/sh").is_some());
        assert!(which("/definitely/missing/path").is_none());
    }

    #[test]
    fn run_cmd_timeout_captures_stdout_stderr_and_stdin() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());

        let result = run_cmd_timeout(&["/bin/sh", "-c", "printf out; printf err >&2"], 3000, None);
        assert!(result.success());
        assert_eq!(result.code, 0);
        assert_eq!(result.stdout, "out");
        assert_eq!(result.stderr, "err");
        assert!(!result.timed_out);

        let echoed = run_cmd_timeout(&["/bin/cat"], 3000, Some(b"hello stdin"));
        assert_eq!(echoed.code, 0);
        assert_eq!(echoed.stdout, "hello stdin");

        let missing = run_cmd_timeout(&["clarity-missing-cmd-xyz"], 1000, None);
        assert_eq!(missing.code, 127);
        assert!(!missing.timed_out);
        assert!(missing.stderr.contains("command not found"));
        assert_no_direct_children();
    }

    #[test]
    fn run_cmd_timeout_drains_large_pipes_without_deadlock() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let script = "i=0; while [ $i -lt 2000 ]; do \
            printf 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'; \
            printf 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' >&2; \
            i=$((i+1)); done";
        let result = run_cmd_timeout(&["/bin/sh", "-c", script], 10_000, None);
        assert!(result.success(), "stderr: {}", result.stderr);
        assert_eq!(result.stdout.len(), 2000 * 50);
        assert_eq!(result.stderr.len(), 2000 * 50);
    }

    #[test]
    fn run_cmd_timeout_kills_and_reaps_on_timeout() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let start = Instant::now();
        let result = run_cmd_timeout(&["/bin/sleep", "10"], 120, None);
        let elapsed = start.elapsed();
        assert!(result.timed_out);
        assert_eq!(result.code, 124);
        assert_eq!(result.stderr, "timeout");
        assert!(elapsed < Duration::from_secs(3), "killed too slowly: {elapsed:?}");
        assert_no_direct_children();
    }

    #[test]
    fn run_cmd_env_timeout_applies_extra_env() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let result = run_cmd_env_timeout(
            &["/bin/sh", "-c", "printf '%s-%s' \"$LC_ALL\" \"$CLARITY_TEST\""],
            &[("LC_ALL", "C"), ("CLARITY_TEST", "ok")],
            3000,
            None,
        );
        assert!(result.success());
        assert_eq!(result.stdout, "C-ok");
    }

    #[test]
    fn run_python_helper_json_parses_json_and_reports_errors() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = unique_dir("helper");
        let script = dir.join("helper.py");
        fs::write(
            &script,
            "import json, sys\nprint(json.dumps({'ok': True, 'args': sys.argv[1:]}))\n",
        )
        .unwrap();

        let value = run_python_helper_json(&script, &["list", "--json"], 5000)
            .expect("helper JSON");
        assert_eq!(value["ok"], serde_json::Value::Bool(true));
        assert_eq!(
            value["args"],
            serde_json::json!(["list", "--json"])
        );

        let bad_json = dir.join("bad.py");
        fs::write(&bad_json, "print('not json')\n").unwrap();
        assert!(run_python_helper_json(&bad_json, &[] as &[&str], 5000).is_err());

        let failing = dir.join("fail.py");
        fs::write(&failing, "import sys\nsys.stderr.write('boom\\n')\nsys.exit(3)\n").unwrap();
        let err = run_python_helper_json(&failing, &[] as &[&str], 5000).unwrap_err();
        assert!(err.contains("boom"), "unexpected error: {err}");

        let slow = dir.join("slow.py");
        fs::write(&slow, "import time\ntime.sleep(10)\n").unwrap();
        let start = Instant::now();
        let err = run_python_helper_json(&slow, &[] as &[&str], 120).unwrap_err();
        assert!(err.contains("timed out"), "unexpected error: {err}");
        assert!(start.elapsed() < Duration::from_secs(3));
        assert_no_direct_children();

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn run_cmd_timeout_kills_process_tree_with_inherited_pipes() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let start = Instant::now();
        // The background sleep inherits stdout/stderr and stays alive after the
        // shell itself exits or is killed; process-group SIGKILL must clean it
        // up, and the timeout path must not block joining pipe reader threads.
        let result = run_cmd_timeout(
            &["/bin/sh", "-c", "sleep 30 & sleep 30"],
            300,
            None,
        );
        let elapsed = start.elapsed();
        assert!(result.timed_out);
        assert_eq!(result.code, 124);
        assert!(
            elapsed < Duration::from_secs(2),
            "run_command_timeout hung on leaked grandchildren: {elapsed:?}"
        );
        assert_no_direct_children();
    }

    #[test]
    fn run_python_helper_json_accepts_structured_json_on_nonzero_exit() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = unique_dir("helper-nonzero");
        let conflict = dir.join("conflict.py");
        fs::write(
            &conflict,
            "import json, sys\nprint(json.dumps({'status': 'conflict', 'key': 'x'}))\nsys.exit(2)\n",
        )
        .unwrap();
        let value = run_python_helper_json(&conflict, &[] as &[&str], 5000)
            .expect("structured JSON on exit 2 should be Ok");
        assert_eq!(value["status"], serde_json::Value::String("conflict".to_string()));
        assert_eq!(value["key"], serde_json::Value::String("x".to_string()));

        let non_json = dir.join("non_json.py");
        fs::write(
            &non_json,
            "import sys\nprint('plain failure')\nsys.stderr.write('bad things\\n')\nsys.exit(2)\n",
        )
        .unwrap();
        let err = run_python_helper_json(&non_json, &[] as &[&str], 5000).unwrap_err();
        assert!(err.contains("bad things"), "unexpected error: {err}");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn managed_child_kills_and_reaps_on_drop() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let mut cmd = Command::new("/bin/sleep");
        cmd.arg("30");
        let child = ManagedChild::spawn(&mut cmd).expect("spawn sleep");
        let pid = child.id().expect("child pid") as libc::pid_t;
        assert!(pid > 0);
        let alive = unsafe { libc::kill(pid, 0) };
        assert_eq!(alive, 0, "child should be alive after spawn");

        let mut child = child;
        child.kill_and_wait();
        // Reaped: pid no longer exists (ESRCH).
        let gone = unsafe { libc::kill(pid, 0) };
        assert_eq!(gone, -1);
        assert_eq!(
            io::Error::last_os_error().raw_os_error(),
            Some(libc::ESRCH)
        );

        // Drop path: spawn another child, drop without explicit kill.
        let mut cmd2 = Command::new("/bin/sleep");
        cmd2.arg("30");
        let child2 = ManagedChild::spawn(cmd2).expect("spawn sleep owned command");
        let pid2 = child2.id().unwrap() as libc::pid_t;
        drop(child2);
        let gone2 = unsafe { libc::kill(pid2, 0) };
        assert_eq!(gone2, -1);
        assert_eq!(
            io::Error::last_os_error().raw_os_error(),
            Some(libc::ESRCH)
        );
        assert_no_direct_children();
    }

    #[test]
    fn spawn_detached_runs_in_cwd_and_leaves_no_zombie() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = unique_dir("detached");
        let marker = dir.join("marker.txt");

        spawn_detached(
            &["/bin/sh", "-c", "printf detached-ok > marker.txt"],
            Some(&dir),
        )
        .expect("spawn detached");

        let deadline = Instant::now() + Duration::from_secs(5);
        while !marker.exists() && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(fs::read_to_string(&marker).unwrap(), "detached-ok");

        // The grandchild is not a direct child; nothing to wait for and no
        // zombie is ever left behind.
        assert_no_direct_children();

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn spawn_detached_rejects_missing_command() {
        let _lock = PROC_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let err = spawn_detached(&["clarity-missing-detached-xyz"], None).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::NotFound);
    }
}
