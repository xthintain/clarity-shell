//! Process filtering, flat/tree row construction, subtree PSS aggregation and
//! ancestor-safe post-order subtree kill ordering.

use std::cmp::Ordering;
use std::collections::{HashMap, HashSet};

use crate::collector::ProcInfo;

#[derive(Debug, Clone)]
pub struct ProcRowData {
    pub proc: ProcInfo,
    pub depth: i32,
    pub has_children: bool,
    pub expanded: bool,
    pub subtree_count: i64,
    pub display_cpu: f64,
    pub display_mem: u64,
    pub display_threads: i64,
    pub subtree_cpu: f64,
    pub subtree_mem: u64,
    pub subtree_threads: i64,
    pub tree_mode: bool,
}

pub struct TreeBuildResult {
    pub rows: Vec<ProcRowData>,
    pub children: HashMap<i32, Vec<i32>>,
    pub parent_map: HashMap<i32, i32>,
}

pub fn matches_filter(p: &ProcInfo, scope: &str, q: &str, my_uid: u32) -> bool {
    if scope == "mine" && p.uid != my_uid {
        return false;
    }
    if scope == "active" && p.cpu_pct < 0.2 && p.state != "R" {
        return false;
    }
    if !q.is_empty() {
        let pid_str = p.pid.to_string();
        if !p.name.to_lowercase().contains(q)
            && !pid_str.contains(q)
            && !p.cmdline.to_lowercase().contains(q)
            && !p.user.to_lowercase().contains(q)
            && !p.role.to_lowercase().contains(q)
        {
            return false;
        }
    }
    true
}

pub fn build_flat_rows(
    procs: &HashMap<i32, ProcInfo>,
    scope: &str,
    q: &str,
    sort_key: &str,
    sort_desc: bool,
    my_uid: u32,
) -> Vec<ProcRowData> {
    let mut filtered: Vec<&ProcInfo> = procs
        .values()
        .filter(|p| matches_filter(p, scope, q, my_uid))
        .collect();

    let cmp = |a: &&ProcInfo, b: &&ProcInfo| -> Ordering {
        let ord = match sort_key {
            "name" | "user" | "state" => {
                let key_a = match sort_key {
                    "name" => a.name.to_lowercase(),
                    "user" => a.user.to_lowercase(),
                    _ => a.state.clone(),
                };
                let key_b = match sort_key {
                    "name" => b.name.to_lowercase(),
                    "user" => b.user.to_lowercase(),
                    _ => b.state.clone(),
                };
                key_a.cmp(&key_b).then_with(|| b.rss_bytes.cmp(&a.rss_bytes))
            }
            "cpu_pct" => f64_ord(a.cpu_pct, b.cpu_pct).then_with(|| a.rss_bytes.cmp(&b.rss_bytes)),
            "pid" => a.pid.cmp(&b.pid),
            "threads" => a.threads.cmp(&b.threads),
            _ => a.rss_bytes.cmp(&b.rss_bytes),
        };
        if sort_desc {
            ord.reverse()
        } else {
            ord
        }
    };
    filtered.sort_by(cmp);

    filtered
        .into_iter()
        .map(|p| ProcRowData {
            proc: p.clone(),
            depth: 0,
            has_children: false,
            expanded: false,
            subtree_count: 1,
            display_cpu: p.cpu_pct,
            display_mem: p.rss_bytes,
            display_threads: p.threads,
            subtree_cpu: p.cpu_pct,
            subtree_mem: p.rss_bytes,
            subtree_threads: p.threads,
            tree_mode: false,
        })
        .collect()
}

fn f64_ord(a: f64, b: f64) -> Ordering {
    a.partial_cmp(&b).unwrap_or(Ordering::Equal)
}

#[derive(Debug, Clone, Copy, Default)]
struct Agg {
    count: i64,
    cpu: f64,
    priv_bytes: u64,
    max_shared: u64,
    threads: i64,
}

impl Agg {
    fn memory(&self) -> u64 {
        self.priv_bytes.saturating_add(self.max_shared)
    }
}

struct TreeCtx<'a> {
    procs: &'a HashMap<i32, ProcInfo>,
    children: &'a mut HashMap<i32, Vec<i32>>,
    agg: &'a mut HashMap<i32, Agg>,
    visiting: &'a mut HashSet<i32>,
    filtering: bool,
    scope: &'a str,
    q: &'a str,
    my_uid: u32,
    cpu_count: usize,
}

impl TreeCtx<'_> {
    fn compute(&mut self, pid: i32) -> (bool, Agg) {
        if self.visiting.contains(&pid) {
            return (false, Agg::default());
        }
        self.visiting.insert(pid);
        let Some(_) = self.procs.get(&pid) else {
            self.visiting.remove(&pid);
            return (false, Agg::default());
        };
        let matched = if self.filtering {
            let p = &self.procs[&pid];
            matches_filter(p, self.scope, self.q, self.my_uid)
        } else {
            true
        };
        let (cpu_p, priv_p, sh_p, th_p) = {
            let p = &self.procs[&pid];
            (p.cpu_pct, p.priv_bytes, p.shared_bytes, p.threads)
        };
        let kids = self.children.get(&pid).cloned().unwrap_or_default();

        let mut kept_kids: Vec<i32> = Vec::new();
        let mut cnt = 1i64;
        let mut cpu_s = cpu_p;
        let mut priv_s = priv_p;
        let mut max_sh = sh_p;
        let mut th_s = th_p;

        for cpid in kids {
            let (ck, ca) = self.compute(cpid);
            if ck {
                kept_kids.push(cpid);
                cnt += ca.count;
                cpu_s += ca.cpu;
                priv_s = priv_s.saturating_add(ca.priv_bytes);
                if ca.max_shared > max_sh {
                    max_sh = ca.max_shared;
                }
                th_s += ca.threads;
            }
        }
        let kept_nonempty = !kept_kids.is_empty();
        self.children.insert(pid, kept_kids);
        let keep = matched || kept_nonempty;
        let cpu_s = cpu_s.min(100.0 * self.cpu_count as f64);
        let agg = Agg {
            count: cnt,
            cpu: cpu_s,
            priv_bytes: priv_s,
            max_shared: max_sh,
            threads: th_s,
        };
        self.agg.insert(pid, agg);
        self.visiting.remove(&pid);
        (keep, agg)
    }
}

fn node_cmp(
    a: i32,
    b: i32,
    procs: &HashMap<i32, ProcInfo>,
    agg: &HashMap<i32, Agg>,
    sort_key: &str,
) -> Ordering {
    let pa = &procs[&a];
    let pb = &procs[&b];
    let aa = agg.get(&a).copied().unwrap_or_default();
    let ab = agg.get(&b).copied().unwrap_or_default();
    let smem_a = aa.memory();
    let smem_b = ab.memory();
    match sort_key {
        "name" => pa
            .name
            .to_lowercase()
            .cmp(&pb.name.to_lowercase())
            .then_with(|| smem_b.cmp(&smem_a)),
        "user" => pa
            .user
            .to_lowercase()
            .cmp(&pb.user.to_lowercase())
            .then_with(|| smem_b.cmp(&smem_a)),
        "state" => pa.state.cmp(&pb.state).then_with(|| smem_b.cmp(&smem_a)),
        "pid" => pa.pid.cmp(&pb.pid),
        "cpu_pct" => f64_ord(aa.cpu, ab.cpu).then_with(|| smem_a.cmp(&smem_b)),
        "threads" => aa.threads.cmp(&ab.threads).then_with(|| smem_a.cmp(&smem_b)),
        _ => smem_a.cmp(&smem_b).then_with(|| f64_ord(aa.cpu, ab.cpu)),
    }
}

fn sort_nodes(
    nodes: &mut [i32],
    procs: &HashMap<i32, ProcInfo>,
    agg: &HashMap<i32, Agg>,
    sort_key: &str,
    sort_desc: bool,
) {
    nodes.sort_by(|a, b| {
        let ord = node_cmp(*a, *b, procs, agg, sort_key);
        if sort_desc {
            ord.reverse()
        } else {
            ord
        }
    });
}

#[allow(clippy::too_many_arguments)]
fn emit_node(
    pid: i32,
    depth: i32,
    procs: &HashMap<i32, ProcInfo>,
    children: &HashMap<i32, Vec<i32>>,
    agg: &HashMap<i32, Agg>,
    expanded_pids: &HashSet<i32>,
    sort_key: &str,
    sort_desc: bool,
    auto_expand_filter: bool,
    rows: &mut Vec<ProcRowData>,
) {
    let p = &procs[&pid];
    let kids = children.get(&pid).cloned().unwrap_or_default();
    let has_kids = !kids.is_empty();
    let expanded = has_kids && (auto_expand_filter || expanded_pids.contains(&pid));
    let a = agg.get(&pid).copied().unwrap_or_default();
    let smem = a.memory();
    let (disp_cpu, disp_mem, disp_th) = if has_kids {
        (a.cpu, smem, a.threads)
    } else {
        (p.cpu_pct, p.rss_bytes, p.threads)
    };
    rows.push(ProcRowData {
        proc: p.clone(),
        depth,
        has_children: has_kids,
        expanded,
        subtree_count: a.count,
        display_cpu: disp_cpu,
        display_mem: disp_mem,
        display_threads: disp_th,
        subtree_cpu: a.cpu,
        subtree_mem: smem,
        subtree_threads: a.threads,
        tree_mode: true,
    });
    if expanded {
        let mut sorted_kids = kids;
        sort_nodes(&mut sorted_kids, procs, agg, sort_key, sort_desc);
        for cpid in sorted_kids {
            emit_node(
                cpid,
                depth + 1,
                procs,
                children,
                agg,
                expanded_pids,
                sort_key,
                sort_desc,
                auto_expand_filter,
                rows,
            );
        }
    }
}

#[allow(clippy::too_many_arguments)]
pub fn build_tree_rows(
    procs: &HashMap<i32, ProcInfo>,
    scope: &str,
    q: &str,
    expanded_pids: &mut HashSet<i32>,
    sort_key: &str,
    sort_desc: bool,
    my_uid: u32,
    cpu_count: usize,
) -> TreeBuildResult {
    let mut out_children: HashMap<i32, Vec<i32>> = HashMap::new();
    let mut parent_map: HashMap<i32, i32> = HashMap::new();
    if procs.is_empty() {
        return TreeBuildResult {
            rows: Vec::new(),
            children: out_children,
            parent_map,
        };
    }

    let mut transparent: HashSet<i32> = HashSet::new();
    transparent.insert(0);
    transparent.insert(1);
    for (&pid, p) in procs {
        if p.name == "systemd" && (pid == 1 || p.cmdline.contains("--user")) {
            transparent.insert(pid);
        } else if matches!(
            p.name.as_str(),
            "login"
                | "start-hyprland"
                | "gdm-wayland-ses"
                | "sddm-helper"
                | "sshd-session"
        ) {
            transparent.insert(pid);
        }
    }

    let mut children: HashMap<i32, Vec<i32>> = HashMap::new();
    let mut roots: Vec<i32> = Vec::new();
    for (&pid, p) in procs {
        let par = p.ppid;
        if procs.contains_key(&par)
            && par != pid
            && !transparent.contains(&par)
            && !transparent.contains(&pid)
        {
            children.entry(par).or_default().push(pid);
            parent_map.insert(pid, par);
        } else {
            roots.push(pid);
        }
    }

    if !expanded_pids.is_empty() {
        expanded_pids.retain(|pid| procs.contains_key(pid));
    }

    let filtering = scope != "all" || !q.is_empty();
    let mut agg: HashMap<i32, Agg> = HashMap::new();
    let mut visiting: HashSet<i32> = HashSet::new();
    let mut kept_roots: Vec<i32> = Vec::new();
    {
        let mut ctx = TreeCtx {
            procs,
            children: &mut children,
            agg: &mut agg,
            visiting: &mut visiting,
            filtering,
            scope,
            q,
            my_uid,
            cpu_count,
        };
        for rpid in roots {
            let (keep, _) = ctx.compute(rpid);
            if keep {
                kept_roots.push(rpid);
            }
        }
    }
    out_children = children;
    sort_nodes(&mut kept_roots, procs, &agg, sort_key, sort_desc);

    let mut rows: Vec<ProcRowData> = Vec::new();
    let auto_expand_filter = !q.is_empty() || scope == "active";
    for rpid in kept_roots {
        emit_node(
            rpid,
            0,
            procs,
            &out_children,
            &agg,
            expanded_pids,
            sort_key,
            sort_desc,
            auto_expand_filter,
            &mut rows,
        );
    }
    TreeBuildResult {
        rows,
        children: out_children,
        parent_map,
    }
}

/// Return post-order list of PIDs in subtree (children before parent),
/// never including clarity-monitor itself or its ancestors.
pub fn collect_subtree_pids(
    root_pid: i32,
    my_pid: i32,
    procs: &HashMap<i32, ProcInfo>,
    children: &HashMap<i32, Vec<i32>>,
) -> Vec<i32> {
    let mut protected: HashSet<i32> = HashSet::new();
    protected.insert(my_pid);
    let mut cur = my_pid;
    for _ in 0..32 {
        let Some(pr) = procs.get(&cur) else {
            break;
        };
        if pr.ppid <= 1 || protected.contains(&pr.ppid) {
            break;
        }
        protected.insert(pr.ppid);
        cur = pr.ppid;
    }

    fn dfs(
        u: i32,
        children: &HashMap<i32, Vec<i32>>,
        protected: &HashSet<i32>,
        seen: &mut HashSet<i32>,
        order: &mut Vec<i32>,
    ) {
        if !seen.insert(u) {
            return;
        }
        if let Some(kids) = children.get(&u) {
            for &c in kids {
                dfs(c, children, protected, seen, order);
            }
        }
        if !protected.contains(&u) {
            order.push(u);
        }
    }

    let mut order = Vec::new();
    let mut seen = HashSet::new();
    dfs(root_pid, children, &protected, &mut seen, &mut order);
    order
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::collector::infer_proc_role;

    fn proc(pid: i32, ppid: i32, name: &str, cpu: f64, rss: u64, sh: u64, th: i64) -> ProcInfo {
        ProcInfo {
            pid,
            ppid,
            name: name.to_string(),
            user: "alice".to_string(),
            uid: 1000,
            state: "S".to_string(),
            cpu_pct: cpu,
            rss_bytes: rss,
            shared_bytes: sh,
            priv_bytes: rss.saturating_sub(sh),
            threads: th,
            nice: 0,
            cmdline: name.to_string(),
            role: infer_proc_role(name, name),
            starttime: Vec::new(),
        }
    }

    fn map(items: Vec<ProcInfo>) -> HashMap<i32, ProcInfo> {
        items.into_iter().map(|p| (p.pid, p)).collect()
    }

    #[test]
    fn subtree_pss_memory_aggregation_sums_private_and_max_shared() {
        // Parent: rss=300, shared=100 => priv=200
        // Child:  rss=500, shared=300 => priv=200
        // Grandchild: rss=150, shared=50 => priv=100
        // Subtree PSS = (200+200+100) + max(100,300,50) = 800
        let procs = map(vec![
            proc(10, 1, "parent", 5.0, 300, 100, 2),
            proc(11, 10, "child", 10.0, 500, 300, 3),
            proc(12, 11, "grand", 2.0, 150, 50, 1),
            proc(20, 1, "solo", 7.0, 400, 0, 4),
        ]);
        // Make pid 11's private 200 and pid 12's private 100 explicit.
        let mut procs = procs;
        procs.get_mut(&11).unwrap().priv_bytes = 200;
        procs.get_mut(&12).unwrap().priv_bytes = 100;
        procs.get_mut(&10).unwrap().priv_bytes = 200;

        let mut expanded = HashSet::new();
        expanded.insert(10);
        expanded.insert(11);
        let res = build_tree_rows(
            &procs,
            "all",
            "",
            &mut expanded,
            "rss_bytes",
            true,
            1000,
            8,
        );
        let parent_row = res.rows.iter().find(|r| r.proc.pid == 10).unwrap();
        assert_eq!(parent_row.subtree_count, 3);
        assert_eq!(parent_row.subtree_mem, 800);
        assert!((parent_row.subtree_cpu - 17.0).abs() < 1e-9);
        assert_eq!(parent_row.display_mem, 800);
        assert_eq!(parent_row.display_threads, 6);
        assert!(parent_row.has_children);
        assert!(parent_row.expanded);

        let child_row = res.rows.iter().find(|r| r.proc.pid == 11).unwrap();
        assert_eq!(child_row.subtree_count, 2);
        // child priv 200 + grand priv 100 + max(300,50) = 600
        assert_eq!(child_row.subtree_mem, 600);
        assert!((child_row.subtree_cpu - 12.0).abs() < 1e-9);

        let solo_row = res.rows.iter().find(|r| r.proc.pid == 20).unwrap();
        assert!(!solo_row.has_children);
        assert_eq!(solo_row.subtree_mem, 400);
        assert_eq!(solo_row.display_mem, 400);

        // Collapsed parent still displays subtree totals.
        let mut collapsed = HashSet::new();
        let res2 = build_tree_rows(
            &procs,
            "all",
            "",
            &mut collapsed,
            "rss_bytes",
            true,
            1000,
            8,
        );
        assert_eq!(res2.rows.len(), 2); // parent + solo
        let p2 = res2.rows.iter().find(|r| r.proc.pid == 10).unwrap();
        assert!(!p2.expanded);
        assert_eq!(p2.display_mem, 800);
        assert_eq!(p2.display_cpu, 17.0);
    }

    #[test]
    fn subtree_cpu_aggregation_is_clamped_to_total_cpu_capacity() {
        let procs = map(vec![
            proc(10, 1, "root", 80.0, 100, 0, 1),
            proc(11, 10, "kid", 50.0, 100, 0, 1),
        ]);
        let mut expanded = HashSet::new();
        expanded.insert(10);
        let res = build_tree_rows(&procs, "all", "", &mut expanded, "rss_bytes", true, 1000, 1);
        let r = res.rows.iter().find(|r| r.proc.pid == 10).unwrap();
        assert_eq!(r.subtree_cpu, 100.0);
    }

    #[test]
    fn ancestor_safe_postorder_subtree_kill_set() {
        // Monitor process 100 has ancestor 50 (ppid 1); protected = {100, 50}.
        // Subtree rooted at 60 has children 61 (with child 63) and 62.
        let procs = map(vec![
            proc(50, 1, "shell", 0.0, 0, 0, 1),
            proc(100, 50, "clarity-monitor", 0.0, 0, 0, 1),
            proc(60, 1, "root", 0.0, 0, 0, 1),
            proc(61, 60, "child-a", 0.0, 0, 0, 1),
            proc(62, 60, "child-b", 0.0, 0, 0, 1),
            proc(63, 61, "grandchild", 0.0, 0, 0, 1),
        ]);
        let mut children: HashMap<i32, Vec<i32>> = HashMap::new();
        children.insert(60, vec![61, 62, 100]);
        children.insert(61, vec![63]);
        // Introduce a cycle to verify seen-set protection.
        children.insert(63, vec![61]);

        let order = collect_subtree_pids(60, 100, &procs, &children);
        assert_eq!(order, vec![63, 61, 62, 60]);
        assert!(!order.contains(&100));
        assert!(!order.contains(&50));

        // If the ancestor itself is the subtree root it is protected too.
        let order2 = collect_subtree_pids(100, 100, &procs, &children);
        assert!(!order2.contains(&100));
        assert!(!order2.contains(&50));
        let order3 = collect_subtree_pids(61, 100, &procs, &children);
        assert_eq!(order3, vec![63, 61]);
    }

    #[test]
    fn filtering_retains_matching_descendant_paths() {
        let procs = map(vec![
            proc(1, 0, "init", 0.0, 10, 0, 1),
            proc(10, 1, "chrome", 0.5, 100, 20, 2),
            proc(11, 10, "renderer", 2.0, 200, 50, 3),
            proc(12, 10, "zygote", 0.0, 80, 10, 1),
            proc(20, 1, "ssh", 0.0, 30, 0, 1),
        ]);
        // PID 1/systemd is transparent; rename init to systemd to exercise it.
        let mut procs = procs;
        procs.get_mut(&1).unwrap().name = "systemd".to_string();
        procs.get_mut(&1).unwrap().cmdline = "/sbin/init".to_string();

        let mut expanded = HashSet::new();
        let res = build_tree_rows(
            &procs,
            "all",
            "renderer",
            &mut expanded,
            "rss_bytes",
            true,
            1000,
            8,
        );
        // Search auto-expands the path chrome -> renderer; ssh is filtered out.
        let pids: Vec<i32> = res.rows.iter().map(|r| r.proc.pid).collect();
        assert!(pids.contains(&10));
        assert!(pids.contains(&11));
        assert!(!pids.contains(&12));
        assert!(!pids.contains(&20));
        let parent = res.rows.iter().find(|r| r.proc.pid == 10).unwrap();
        assert!(parent.expanded);
        assert_eq!(parent.subtree_count, 2); // chrome + renderer
        assert_eq!(parent.subtree_mem, (100 - 20) + (200 - 50) + 50);

        // Scope mine filters by uid.
        procs.get_mut(&11).unwrap().uid = 0;
        let mut expanded2 = HashSet::new();
        let res_mine = build_tree_rows(
            &procs,
            "mine",
            "",
            &mut expanded2,
            "rss_bytes",
            true,
            1000,
            8,
        );
        let mine_pids: Vec<i32> = res_mine.rows.iter().map(|r| r.proc.pid).collect();
        assert!(mine_pids.contains(&10));
        assert!(!mine_pids.contains(&11));
    }

    #[test]
    fn flat_rows_sort_and_filter() {
        let procs = map(vec![
            proc(1, 0, "beta", 1.0, 100, 0, 1),
            proc(2, 0, "alpha", 5.0, 50, 0, 1),
            proc(3, 0, "gamma", 0.1, 300, 0, 1),
        ]);
        let rows = build_flat_rows(&procs, "all", "", "name", false, 1000);
        let names: Vec<&str> = rows.iter().map(|r| r.proc.name.as_str()).collect();
        assert_eq!(names, vec!["alpha", "beta", "gamma"]);
        let rows_desc = build_flat_rows(&procs, "all", "", "cpu_pct", true, 1000);
        let cpus: Vec<f64> = rows_desc.iter().map(|r| r.proc.cpu_pct).collect();
        assert_eq!(cpus, vec![5.0, 1.0, 0.1]);
        let active = build_flat_rows(&procs, "active", "", "rss_bytes", true, 1000);
        assert_eq!(active.len(), 2); // gamma (0.1 < 0.2 S) filtered, alpha R? alpha S cpu5 yes
        let search = build_flat_rows(&procs, "all", "2", "rss_bytes", true, 1000);
        assert_eq!(search.len(), 1);
        assert_eq!(search[0].proc.pid, 2);
    }
}
