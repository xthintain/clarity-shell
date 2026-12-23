//! Reusable pool row object for the process list.
//!
//! `ProcRow` is a `glib::Object` subclass that stores the latest `ProcRowData`
//! in place and emits its custom `"changed"` GObject signal after the borrow is
//! dropped, only when a visibly relevant field changed.

use std::cell::RefCell;
use std::rc::Rc;
use std::sync::OnceLock;

use clarity_common::glib;
use glib::prelude::*;
use glib::subclass::prelude::*;

use crate::tree::ProcRowData;

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct ProcRow {
        pub data: RefCell<Option<Rc<ProcRowData>>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for ProcRow {
        const NAME: &'static str = "ClarityProcRow";
        type Type = super::ProcRow;
        type ParentType = glib::Object;
    }

    impl ObjectImpl for ProcRow {
        fn signals() -> &'static [glib::subclass::Signal] {
            static SIGNALS: OnceLock<Vec<glib::subclass::Signal>> = OnceLock::new();
            SIGNALS.get_or_init(|| vec![glib::subclass::Signal::builder("changed").build()])
        }
    }
}

glib::wrapper! {
    pub struct ProcRow(ObjectSubclass<imp::ProcRow>);
}

fn cpu_bucket(v: f64) -> i64 {
    if v.is_finite() {
        (v * 10.0).trunc() as i64
    } else {
        0
    }
}

impl ProcRow {
    pub fn new() -> Self {
        glib::Object::new()
    }

    pub fn data(&self) -> Option<Rc<ProcRowData>> {
        self.imp().data.borrow().clone()
    }

    pub fn with_data<R>(&self, f: impl FnOnce(&ProcRowData) -> R) -> Option<R> {
        let borrow = self.imp().data.borrow();
        borrow.as_deref().map(f)
    }

    fn visibly_same(old: &ProcRowData, d: &ProcRowData) -> bool {
        old.proc.pid == d.proc.pid
            && old.proc.name == d.proc.name
            && old.proc.role == d.proc.role
            && old.proc.state == d.proc.state
            && old.proc.user == d.proc.user
            && old.depth == d.depth
            && old.has_children == d.has_children
            && old.expanded == d.expanded
            && old.subtree_count == d.subtree_count
            && old.tree_mode == d.tree_mode
            && cpu_bucket(old.display_cpu) == cpu_bucket(d.display_cpu)
            && (old.display_mem >> 17) == (d.display_mem >> 17)
            && old.display_threads == d.display_threads
            && (!d.has_children
                || (cpu_bucket(old.proc.cpu_pct) == cpu_bucket(d.proc.cpu_pct)
                    && (old.proc.rss_bytes >> 17) == (d.proc.rss_bytes >> 17)
                    && old.proc.threads == d.proc.threads))
    }

    pub fn set_data(&self, d: impl Into<Rc<ProcRowData>>) {
        let d: Rc<ProcRowData> = d.into();
        let changed = {
            let imp = self.imp();
            let mut slot = imp.data.borrow_mut();
            let changed = match slot.as_ref() {
                Some(old) => !Self::visibly_same(old, &d),
                None => true,
            };
            *slot = Some(d);
            changed
        }; // RefMut dropped before emitting the signal (A-12).
        if changed {
            self.emit_by_name::<()>("changed", &[]);
        }
    }
}

impl Default for ProcRow {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::collector::ProcInfo;
    use std::cell::Cell;
    use std::rc::Rc;

    fn sample_data() -> ProcRowData {
        ProcRowData {
            proc: ProcInfo {
                pid: 42,
                ppid: 1,
                name: "proc".into(),
                user: "alice".into(),
                uid: 1000,
                state: "S".into(),
                cpu_pct: 1.0,
                rss_bytes: 10 * 1024 * 1024,
                shared_bytes: 0,
                priv_bytes: 10 * 1024 * 1024,
                threads: 2,
                nice: 0,
                cmdline: "proc --flag".into(),
                role: "".into(),
                starttime: Vec::new(),
            },
            depth: 0,
            has_children: false,
            expanded: false,
            subtree_count: 1,
            display_cpu: 1.0,
            display_mem: 10 * 1024 * 1024,
            display_threads: 2,
            subtree_cpu: 1.0,
            subtree_mem: 10 * 1024 * 1024,
            subtree_threads: 2,
            tree_mode: false,
        }
    }

    #[test]
    fn set_data_emits_changed_only_after_observable_diff() {
        let row = ProcRow::new();
        let hits = Rc::new(Cell::new(0i32));
        let hits_cb = hits.clone();
        let row_for_cb = row.clone();
        let handler = row.connect_local("changed", false, move |_values| {
            // Inside the signal the RefCell must not be borrowed (RefMut dropped).
            assert!(row_for_cb.try_borrow_data_for_test());
            hits_cb.set(hits_cb.get() + 1);
            None
        });

        let d = sample_data();
        row.set_data(d.clone());
        assert_eq!(hits.get(), 1);
        // Identical data: no signal.
        row.set_data(d.clone());
        assert_eq!(hits.get(), 1);

        // Sub-threshold change in display_cpu (same int(cpu*10) bucket) and
        // cmdline-only change: no signal.
        let mut subtle = d.clone();
        subtle.display_cpu = 1.01;
        subtle.proc.cpu_pct = 1.01;
        subtle.proc.cmdline = "different".into();
        row.set_data(subtle);
        assert_eq!(hits.get(), 1);

        // Visible change triggers signal.
        let mut big = d.clone();
        big.display_cpu = 2.0;
        row.set_data(big);
        assert_eq!(hits.get(), 2);

        row.disconnect(handler);
        let mut after = d.clone();
        after.proc.pid = 99;
        row.set_data(after);
        assert_eq!(hits.get(), 2, "disconnected handler must not fire");
        assert_eq!(row.data().unwrap().proc.pid, 99);
    }

    #[test]
    fn parent_rows_also_diff_against_own_proc_metrics() {
        let row = ProcRow::new();
        let hits = Rc::new(Cell::new(0i32));
        let hits_cb = hits.clone();
        let handler = row.connect_local("changed", false, move |_| {
            hits_cb.set(hits_cb.get() + 1);
            None
        });
        let mut d = sample_data();
        d.has_children = true;
        d.expanded = true;
        row.set_data(d.clone());
        assert_eq!(hits.get(), 1);
        row.set_data(d.clone());
        assert_eq!(hits.get(), 1);

        // Same displayed subtree metrics, but own proc CPU changed enough.
        let mut parent_change = d.clone();
        parent_change.proc.cpu_pct = 5.0;
        row.set_data(parent_change);
        assert_eq!(hits.get(), 2);
        row.disconnect(handler);
    }

    impl ProcRow {
        fn try_borrow_data_for_test(&self) -> bool {
            self.imp().data.try_borrow().is_ok()
        }
    }
}
