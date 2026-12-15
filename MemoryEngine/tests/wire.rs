//! End-to-end tests through the exported C functions. The short vectors
//! below are elementary geometry for validating cosine arithmetic. No
//! semantic retrieval claims are based on these values.
use daymark_memory::{dm_memory_call, dm_memory_free, dm_memory_version};
use serde_json::{Value, json};
use std::ffi::{CStr, CString};
use std::fs;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

struct Scratch(PathBuf);
impl Scratch {
    fn new() -> Self {
        static N: AtomicUsize = AtomicUsize::new(0);
        let p = std::env::temp_dir().join(format!(
            "daymark-wire-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        fs::DirBuilder::new().mode(0o700).create(&p).unwrap();
        Self(p)
    }
    fn send(&self, q: Value) -> Value {
        send(&self.0, q)
    }
    fn rejected(&self, mut q: Value) {
        q["root"] = json!(self.0);
        let response = ffi(&serde_json::to_vec(&q).unwrap());
        assert_eq!(response["ok"], false, "{q} => {response}");
        assert!(response["error"].is_string());
    }
    fn stats(&self) -> Value {
        self.send(json!({"op":"stats"}))
    }
    fn counts(&self, edges: u64, nodes: u64, vectors: u64) {
        let s = self.stats();
        assert_eq!(
            (
                s["edges"].as_u64().unwrap(),
                s["nodes"].as_u64().unwrap(),
                s["vectors"].as_u64().unwrap()
            ),
            (edges, nodes, vectors),
            "{s}"
        );
    }
}
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn ffi(bytes: &[u8]) -> Value {
    let q = CString::new(bytes).unwrap();
    // SAFETY: the argument lives through the call and the return is copied
    // before being returned to the same Rust library for deallocation.
    unsafe {
        let response = dm_memory_call(q.as_ptr());
        assert!(!response.is_null());
        let out = CStr::from_ptr(response).to_bytes().to_vec();
        dm_memory_free(response);
        serde_json::from_slice(&out).unwrap()
    }
}

fn send(path: &Path, mut q: Value) -> Value {
    q["root"] = json!(path);
    let response = ffi(&serde_json::to_vec(&q).unwrap());
    assert_eq!(response["ok"], true, "{q} => {response}");
    response
}

fn edge(id: &str, a: &str, b: &str, project: &str, text: &str) -> Value {
    json!({"id":id,"subject":a,"predicate":"uses_storage","object":b,"project":project,"text":text})
}

fn ids(response: &Value) -> Vec<&str> {
    response["hits"]
        .as_array()
        .unwrap()
        .iter()
        .map(|h| h["id"].as_str().unwrap())
        .collect()
}

#[test]
fn invalid_requests_fail_without_echo_or_mutation() {
    assert_eq!(dm_memory_version(), 1);
    // SAFETY: the ABI explicitly permits null pointers.
    unsafe {
        dm_memory_free(std::ptr::null_mut());
        let out = dm_memory_call(std::ptr::null());
        assert!(CStr::from_ptr(out).to_str().unwrap().contains("false"));
        dm_memory_free(out);
    }
    for raw in [
        b"{".as_slice(),
        b"[1]",
        b"document",
        &[0xff],
        br#"{"op":"stats"}"#,
    ] {
        assert_eq!(ffi(raw)["ok"], false);
    }
    let s = Scratch::new();
    let mut valid = edge("v", "a", "b", "p", "PRIVATE");
    valid["vectors"] = json!([[1.0, 0.0]]);
    let mut wrong = valid.clone();
    wrong["id"] = json!("w");
    wrong["vectors"] = json!([[1.0]]);
    for bad in [
        json!({"op":"no-such-function"}),
        json!({"op":"search","hops":5}),
        json!({"op":"path","hops":0,"start":"a","end":"b"}),
        json!({"op":"path","hops":17,"start":"a","end":"b"}),
        json!({"op":"path","start":"a","end":"b","exclude": [""]}),
        json!({"op":"path","start":"a","end":"b","exclude": vec!["z";1025]}),
        json!({"op":"path","start":"a","end":"b","forward_only":"true"}),
        json!({"op":"neighbors","limit":101,"id":"e"}),
        json!({"op":"search","limit":501}),
        json!({"op":"search","vector":[0.0,0.0]}),
        json!({"op":"apply","upsert":[valid,wrong]}),
        json!({"op":"apply","upsert":[valid,valid]}),
        json!({"op":"apply","remove":[""]}),
        json!({"op":"apply","upsert":[edge("z","a","","p","secret")]}),
        json!({"op":"apply","upsert":[edge("z","a","b","p",&"x".repeat(131073))]}),
        json!({"op":"stats","project":"p"}),
        json!({"op":"stats","private":"not in schema"}),
    ] {
        s.rejected(bad);
    }
    s.counts(0, 0, 0);
    s.send(json!({"op":"apply","upsert":[valid]}));
    let before = s.stats();
    s.rejected(json!({"op":"apply","remove":["v"],"upsert":[wrong]}));
    s.rejected(json!({"op":"search","vector":[1.0]}));
    assert_eq!(before, s.stats());
}

#[test]
fn incremental_replace_delete_and_replay() {
    let s = Scratch::new();
    let mut a = edge("a", "one", "two", "", "waterfall");
    let b = edge("b", "two", "two", "", "loop");
    s.send(json!({"op":"apply","upsert":[a,b]}));
    s.counts(2, 2, 0);
    let first = s.stats();
    s.send(json!({"op":"apply","remove":["a","none"],"upsert":[a,b]}));
    assert_eq!(s.stats(), first, "exact replay need not grow the log");
    a["subject"] = json!("three");
    a["object"] = json!("four");
    a["text"] = json!("rain");
    a["vectors"] = json!([[3., 4.], [0., 1.]]);
    s.send(json!({"op":"apply","remove":["a"],"upsert":[a]}));
    s.counts(2, 3, 2);
    let changed = s.stats();
    s.send(json!({"op":"apply","upsert":[a]}));
    assert_eq!(changed, s.stats());
    assert!(ids(&s.send(json!({"op":"search","query":"waterfall"}))).is_empty());
    assert!(ids(&s.send(json!({"op":"search","seeds":["one"]}))).is_empty());
    assert_eq!(ids(&s.send(json!({"op":"search","seeds":["two"]}))), ["b"]);
    s.send(json!({"op":"apply","remove":["b","b"]}));
    s.counts(1, 2, 2);
    s.send(json!({"op":"compact"}));
    assert_eq!(s.stats()["journal_bytes"], 0);
    s.counts(1, 2, 2);
    assert_eq!(ids(&s.send(json!({"op":"search","query":"rain"}))), ["a"]);
    s.send(json!({"op":"apply","remove":["a"]}));
    s.counts(0, 0, 0);
    assert_eq!(s.stats()["dimensions"], 2);
    s.send(json!({"op":"reset"}));
    assert_eq!(s.stats()["dimensions"], 0);
    a["vectors"] = json!([[1., 0., 0.]]);
    s.send(json!({"op":"apply","upsert":[a]}));
    s.counts(1, 2, 1);
}

#[test]
fn directed_paths_reroute_after_rejections_without_changing_the_graph() {
    let s = Scratch::new();
    let nodes = [
        edge("1", "B", "A", "p", "one"),
        edge("2", "A", "B", "p", "two"),
        edge("3", "A", "C", "p", "three"),
        edge("4", "C", "B", "p", "four"),
        edge("5", "A", "B", "other", "five"),
    ];
    s.send(json!({"op":"apply","upsert":nodes}));
    let ask = |a: &str, b: &str, skip: Vec<&str>| {
        s.send(json!({
            "op":"path","project":"p","start":a,"end":b,"forward_only":true,"exclude":skip
        }))["path"]
            .clone()
    };
    assert_eq!(ask("A", "B", vec![]), json!(["2"]));
    assert_eq!(ask("B", "A", vec!["2"]), json!(["1"]));
    assert_eq!(ask("A", "B", vec!["2", "missing", "2"]), json!(["3", "4"]));
    assert_eq!(ask("A", "B", vec!["2", "3"]), json!([]));
    assert_eq!(ask("B", "C", vec!["1"]), json!([]));
    assert_eq!(
        s.send(json!({"op":"path","project":"p","start":"A","end":"B","exclude":["1","2"]}))["path"],
        json!(["3", "4"])
    );
    assert_eq!(
        s.send(json!({"op":"path","project":"p","start":"A","end":"B"}))["path"],
        json!(["1"])
    );
    s.send(json!({"op":"apply","remove":["2"]}));
    assert_eq!(ask("A", "B", vec![]), json!(["3", "4"]));
    s.send(json!({"op":"compact"}));
    assert_eq!(ask("A", "B", vec![]), json!(["3", "4"]));
    assert_eq!(ask("B", "A", vec![]), json!(["1"]));
}

#[test]
fn graph_seeds_cycles_shortest_paths_and_parallel_edges() {
    let s = Scratch::new();
    let nodes = [
        edge("1", "A", "B", "work", "sapphire"),
        edge("2", "B", "C", "work", "onyx"),
        edge("3", "D", "C", "work", "iridium"),
        edge("4", "D", "E", "work", "oxide"),
        edge("5", "D", "D", "work", "tungsten"),
        edge("6", "A", "E", "home", "gold"),
        edge("7", "B", "A", "work", "silver"),
    ];
    s.send(json!({"op":"apply","upsert":nodes}));
    s.counts(7, 5, 0);
    let hits = s.send(json!({"op":"search","seeds":["A"],"project":"work","hops":4}));
    assert_eq!(ids(&hits), ["1", "7", "2", "3", "4", "5"]);
    assert_eq!(
        hits["hits"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v["hops"].as_u64().unwrap())
            .collect::<Vec<_>>(),
        [1, 1, 2, 3, 4, 4]
    );
    assert_eq!(
        s.send(json!({"op":"path","start":"A","end":"E"}))["path"],
        json!(["6"])
    );
    let path =
        |hops| s.send(json!({"op":"path","start":"E","end":"A","project":"work","hops":hops}));
    assert_eq!(path(3)["path"], json!([]));
    assert_eq!(path(4)["path"], json!(["4", "3", "2", "1"]));
    s.send(json!({"op":"apply","remove":["1"]}));
    assert_eq!(path(4)["path"], json!(["4", "3", "2", "7"]));
    assert_eq!(
        ids(&s.send(json!({"op":"search","seeds":["D"],"hops":0}))),
        Vec::<&str>::new()
    );
    let expanded = s.send(json!({"op":"search","query":"silver","project":"work","hops":2}));
    assert_eq!(ids(&expanded), ["7", "2", "3"]);
    assert_eq!(expanded["hits"][0]["hops"], 0);
}

#[test]
fn scope_applies_before_idf_graph_activation_and_vector_neighbors() {
    let s = Scratch::new();
    let mut a = edge("a", "A", "B", "public", "cobalt blue");
    let mut b = edge("b", "B", "C", "public", "indigo");
    let mut hidden = edge("c", "B", "private", "diary", "cobalt private meeting");
    a["vectors"] = json!([[1., 0.], [0., 1.]]);
    b["vectors"] = json!([[0.8, 0.6]]);
    hidden["vectors"] = json!([[1., 0.]]);
    s.send(json!({"op":"apply","upsert":[a,b]}));
    let scoped_query = || {
        s.send(json!({"op":"search","query":"cobalt","vector":[1.,0.],"project":"public","hops":3}))
    };
    let expected = scoped_query();
    assert_eq!(ids(&expected), ["a", "b"]);
    for step in 0..4 {
        match step {
            0 => {
                s.send(json!({"op":"apply","upsert":[hidden]}));
            }
            1 => {
                s.send(json!({"op":"compact"}));
            }
            2 => {
                hidden["text"] = json!("cobalt cobalt");
                s.send(json!({"op":"apply","upsert":[hidden]}));
            }
            _ => {
                s.send(json!({"op":"compact"}));
            }
        }
        assert_eq!(scoped_query(), expected);
        assert!(
            ids(&s.send(json!({"op":"search","query":"private","project":"public"}))).is_empty()
        );
        assert!(
            ids(&s.send(json!({"op":"search","seeds":["private"],"project":"public"}))).is_empty()
        );
        assert!(ids(&s.send(json!({"op":"neighbors","id":"c","project":"public"}))).is_empty());
        let neighbors = s.send(json!({"op":"neighbors","id":"a","project":"public"}));
        assert_eq!(ids(&neighbors), ["b"]);
        assert!((neighbors["hits"][0]["semantic"].as_f64().unwrap() - 0.8).abs() < 1e-6);
        assert_eq!(
            s.send(json!({"op":"path","start":"A","end":"private","project":"public"}))["path"],
            json!([])
        );
    }
    a["project"] = json!("diary");
    s.send(json!({"op":"apply","upsert":[a]}));
    assert!(ids(&s.send(json!({"op":"search","query":"cobalt","project":"public"}))).is_empty());
    assert_eq!(
        s.send(json!({"op":"path","start":"A","end":"B","project":"public"}))["path"],
        json!([])
    );
}

#[test]
fn korean_normalization_predicate_search_and_maximum_over_fields() {
    let s = Scratch::new();
    let mut a = edge("a", "A", "B", "x", "사진 촬영 일정을 정리했습니다");
    let mut b = edge("b", "B", "C", "x", "Plan the proof review");
    a["vectors"] = json!([[1., 0.], [0., 1.]]);
    b["vectors"] = json!([[0.6, 0.8]]);
    s.send(json!({"op":"apply","upsert":[a,b]}));
    for phrase in ["일정", "일정", "사진 촬영", "정리"] {
        let result = s.send(json!({"op":"search","query":phrase,"hops":0}));
        assert_eq!(ids(&result), ["a"]);
        assert!(result["hits"][0]["lexical"].as_f64().unwrap() > 0.);
        assert_eq!(result["hits"][0]["semantic"], 0.);
    }
    assert_eq!(
        ids(&s.send(json!({"op":"search","query":"ＰＲＯＯＦ","hops":0}))),
        ["b"]
    );
    assert_eq!(
        ids(&s.send(json!({"op":"search","query":"uses_storage","hops":0}))).len(),
        2
    );
    let best = s.send(json!({"op":"search","vector":[0.,1.],"hops":0}));
    assert_eq!(ids(&best), ["a", "b"]);
    assert_eq!(best["hits"][0]["semantic"], 1.);
    assert_eq!(best["hits"][0]["lexical"], 0.);
    let fused = s.send(json!({"op":"search","vector":[0.,1.],"query":"proof","hops":0}));
    assert_eq!(ids(&fused), ["b", "a"]);
}

fn replace(root: &Scratch, name: &str, bytes: &[u8]) {
    let temp = root.0.join("test-replacement.tmp");
    fs::write(&temp, bytes).unwrap();
    fs::rename(&temp, root.0.join(name)).unwrap();
}

#[test]
fn torn_journal_never_partially_applies_a_batch() {
    let s = Scratch::new();
    s.send(json!({"op":"apply","upsert":[edge("a","A","B","p","before")]}));
    let first = fs::read(s.0.join("daymark-v1.log")).unwrap();
    s.send(json!({"op":"apply","remove":["a"],"upsert":[edge("b","C","D","p","after")]}));
    let full = fs::read(s.0.join("daymark-v1.log")).unwrap();
    assert!(full.starts_with(&first));
    let second = full.len() - first.len();
    for cut in [1, 112, 263, 264, 265, second / 2, second - 32, second - 1] {
        replace(&s, "daymark-v1.log", &full[..first.len() + cut]);
        let stats = s.stats();
        assert_eq!(stats["generation"], 1);
        assert_eq!(ids(&s.send(json!({"op":"search","query":"before"}))), ["a"]);
        assert!(ids(&s.send(json!({"op":"search","query":"after"}))).is_empty());
    }
    s.send(json!({"op":"apply","upsert":[edge("c","B","C","p","safe")]}));
    assert_eq!(s.stats()["generation"], 2);
    s.counts(2, 3, 0);
    assert_eq!(
        s.send(json!({"op":"path","start":"A","end":"C"}))["path"],
        json!(["a", "c"])
    );
}

#[test]
fn stale_commit_log_after_snapshot_rename_does_not_resurrect_removals() {
    let s = Scratch::new();
    s.send(json!({"op":"apply","upsert":[edge("a","A","B","p","archived")]}));
    s.send(json!({"op":"apply","remove":["a"]}));
    let log = fs::read(s.0.join("daymark-v1.log")).unwrap();
    s.send(json!({"op":"compact"}));
    let snap = fs::read(s.0.join("daymark-v1.snapshot")).unwrap();
    assert!(!snap.windows(8).any(|x| x == b"archived"));
    replace(&s, "daymark-v1.log", &log);
    replace(&s, ".daymark-v1.partial", b"interrupted");
    s.counts(0, 0, 0);
    assert_eq!(s.stats()["generation"], 3);
    s.send(json!({"op":"apply","upsert":[edge("b","A","D","p","after")]}));
    assert!(!s.0.join(".daymark-v1.partial").exists());
    s.counts(1, 2, 0);
    assert!(ids(&s.send(json!({"op":"search","query":"archived"}))).is_empty());
    s.send(json!({"op":"reset"}));
    assert!(!s.0.join("daymark-v1.log").exists());
    s.counts(0, 0, 0);
}

#[test]
fn checksum_failure_requires_rebuild_and_reset_repairs_it() {
    for snapshot in [true, false] {
        let s = Scratch::new();
        s.send(json!({"op":"apply","upsert":[edge("a","A","B","p","original")]}));
        let file = if snapshot {
            s.send(json!({"op":"compact"}));
            "daymark-v1.snapshot"
        } else {
            "daymark-v1.log"
        };
        let mut bytes = fs::read(s.0.join(file)).unwrap();
        let index = bytes
            .windows(8)
            .position(|chunk| chunk == b"original")
            .unwrap();
        bytes[index] ^= 1;
        replace(&s, file, &bytes);
        s.rejected(json!({"op":"stats"}));
        s.rejected(json!({"op":"search","query":"original"}));
        s.rejected(json!({"op":"apply","remove":["a"]}));
        s.send(json!({"op":"reset"}));
        s.counts(0, 0, 0);
    }
}

#[test]
fn file_modes_and_symlink_rejection() {
    use std::os::unix::fs::{PermissionsExt, symlink};
    let s = Scratch::new();
    let other = s.0.join("external");
    let target = s.0.join("daymark-v1.log");
    fs::write(&other, "private").unwrap();
    symlink(&other, &target).unwrap();
    s.rejected(json!({"op":"apply","upsert":[edge("x","x","y","","blocked")]}));
    assert_eq!(fs::read_to_string(&other).unwrap(), "private");
    fs::remove_file(target).unwrap();
    let sub = s.0.join("workspace-index");
    send(
        &sub,
        json!({"op":"apply","upsert":[edge("x","x","y","","permitted")]}),
    );
    let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode(&sub), 0o700);
    assert_eq!(mode(&sub.join("daymark-v1.log")), 0o600);
    send(&sub, json!({"op":"compact"}));
    assert_eq!(mode(&sub.join("daymark-v1.snapshot")), 0o600);
}

#[test]
fn indexed_segments_survive_repeated_compaction() {
    use std::collections::{HashMap, HashSet};
    let s = Scratch::new();
    let mut reference = HashMap::new();
    let mut generation = 0;
    for i in 0..151 {
        let mut records = Vec::new();
        let mut delete = Vec::new();
        for j in 0..4 {
            let old = format!("e{}", (i * 19 + j) % 51);
            reference.remove(&old);
            delete.push(old);
        }
        for j in 0..7 {
            let id = format!("e{}", (i * 17 + j) % 51);
            let a = format!("n{}", (i * 7 + j) % 31);
            let b = format!("n{}", (i + j) % 29);
            let group = if i % 3 == 0 { "q" } else { "p" };
            records.push(edge(&id, &a, &b, group, &format!("marker{} ", i)));
            reference.insert(id, (a, b, group));
        }
        s.send(json!({"op":"apply","remove":delete,"upsert":records}));
        let stats = s.stats();
        let nodes: HashSet<_> = reference.values().flat_map(|(a, b, _)| [a, b]).collect();
        assert_eq!(stats["edges"], reference.len() as u64);
        assert_eq!(stats["nodes"], nodes.len() as u64);
        assert!(stats["generation"].as_u64().unwrap() > generation);
        generation = stats["generation"].as_u64().unwrap();
        assert!(stats["segments"].as_u64().unwrap() <= 64);
        let found =
            s.send(json!({"op":"search","query":"storage","hops":0,"project":"p","limit":500}));
        let expected: HashSet<_> = reference
            .iter()
            .filter(|(_, (_, _, p))| *p == "p")
            .map(|(id, _)| id.as_str())
            .collect();
        assert_eq!(ids(&found).into_iter().collect::<HashSet<_>>(), expected);
    }
}

#[test]
fn worker_process() {
    let (Some(root), Some(label)) = (
        std::env::var_os("DAYMARK_TEST_MEMORY_DIR"),
        std::env::var_os("DAYMARK_TEST_MEMORY_LABEL"),
    ) else {
        return;
    };
    let label = label.to_str().unwrap();
    assert!(["mac", "cli", "mcp"].contains(&label));
    let root = Path::new(&root);
    assert!(root.starts_with(std::env::temp_dir()));
    assert!(
        root.file_name()
            .unwrap()
            .to_string_lossy()
            .starts_with("daymark-wire-")
    );
    for i in 0..25 {
        let id = format!("{label}-{i}");
        let a = edge(&format!("{id}-a"), "hub", &id, label, "one");
        let b = edge(&format!("{id}-b"), &id, "home", label, "two");
        send(root, json!({"op":"apply","upsert":[a,b]}));
        if i % 9 == 1 {
            send(root, json!({"op":"compact"}));
        }
        let stats = send(root, json!({"op":"stats"}));
        assert_eq!(stats["edges"].as_u64().unwrap() % 2, 0);
        let response = send(
            root,
            json!({"op":"search","query":"storage","project":label,"hops":0,"limit":500}),
        );
        assert_eq!(ids(&response).len(), (i + 1) * 2);
        assert!(
            ids(&response)
                .into_iter()
                .all(|name| name.starts_with(label))
        );
    }
}

#[test]
fn clients_in_different_processes_see_whole_commits() {
    let s = Scratch::new();
    let mut workers = Vec::new();
    for client in ["mac", "cli", "mcp"] {
        workers.push(
            std::process::Command::new(std::env::current_exe().unwrap())
                .args(["--exact", "worker_process", "--nocapture"])
                .env("DAYMARK_TEST_MEMORY_DIR", &s.0)
                .env("DAYMARK_TEST_MEMORY_LABEL", client)
                .stdout(std::process::Stdio::null())
                .spawn()
                .unwrap(),
        );
    }
    for _ in 0..40 {
        let stats = s.stats();
        assert_eq!(stats["edges"].as_u64().unwrap() % 2, 0);
        std::thread::sleep(std::time::Duration::from_millis(2));
    }
    for mut process in workers {
        assert!(process.wait().unwrap().success());
    }
    s.counts(150, 77, 0);
    for client in ["mac", "cli", "mcp"] {
        let found =
            s.send(json!({"op":"search","query":"two","project":client,"limit":500,"hops":0}));
        assert_eq!(ids(&found).len(), 25);
    }
}

#[test]
fn multiple_threads_use_coherent_in_process_mappings() {
    let s = Scratch::new();
    std::thread::scope(|region| {
        for writer in 0..3 {
            let path = &s.0;
            region.spawn(move || {
                for i in 0..10 {
                    let id = format!("w{writer}_{i}");
                    send(
                        path,
                        json!({"op":"apply","upsert":[edge(&id,&id,"root","p","persist")]}),
                    );
                }
            });
        }
        for _ in 0..4 {
            let path = &s.0;
            region.spawn(move || {
                let mut count = 0;
                for _ in 0..100 {
                    let n = send(path, json!({"op":"stats"}))["edges"].as_u64().unwrap();
                    assert!(n >= count);
                    count = n;
                }
            });
        }
    });
    s.counts(30, 31, 0);
}

#[test]
fn folded_journal_keeps_snapshot_and_obscures_deleted_rows() {
    use std::os::unix::fs::MetadataExt;
    let s = Scratch::new();
    let first = [
        edge("a", "x", "y", "p", "removed"),
        edge("b", "y", "z", "p", "replaced"),
        edge("c", "z", "w", "p", "temporary"),
        edge("d", "w", "v", "p", "untouched"),
    ];
    s.send(json!({"op":"apply","upsert":first}));
    s.send(json!({"op":"compact"}));
    let original = s.0.join("daymark-v1.snapshot");
    let inode = fs::metadata(&original).unwrap().ino();
    let mut revised = edge("b", "x", "w", "p", "published");
    revised["vectors"] = json!([[1.0, 0.0]]);
    s.send(json!({"op":"apply","remove":["a","c"],"upsert":[
        revised,
        edge("delta","v","u","p","draft"),
    ]}));
    s.send(json!({"op":"apply","remove":["delta"],"upsert":[
        edge("c","z","w","p","restored"),
    ]}));
    let mut folds = 0;
    for step in 0..145 {
        s.send(json!({"op":"apply","upsert":[
            edge("cursor","x","q","p",&format!("edition{step}")),
        ]}));
        let stats = s.stats();
        if stats["segments"] == 2 {
            folds += 1;
            assert_eq!(fs::metadata(&original).unwrap().ino(), inode);
            s.counts(4, 5, 1);
            let unseen =
                s.send(json!({"op":"search","query":"removed replaced temporary draft","hops":0}));
            assert!(ids(&unseen).is_empty());
            assert_eq!(
                ids(&s.send(json!({"op":"search","query":"restored","hops":0}))),
                ["c"]
            );
            assert_eq!(
                ids(&s.send(json!({"op":"search","vector":[1.,0.],"hops":0}))),
                ["b"]
            );
            assert_eq!(
                ids(&s.send(json!({"op":"search","query":"untouched","hops":0}))),
                ["d"]
            );
        }
    }
    assert!(folds >= 2);
    let log = fs::read(s.0.join("daymark-v1.log")).unwrap();
    let wrong_parent = Scratch::new();
    wrong_parent.send(json!({"op":"compact"}));
    replace(&wrong_parent, "daymark-v1.log", &log);
    wrong_parent.rejected(json!({"op":"stats"}));
    s.send(json!({"op":"apply","remove":["cursor"]}));
    s.send(json!({"op":"compact"}));
    replace(&s, "daymark-v1.log", &log);
    s.counts(3, 4, 1);
    assert!(ids(&s.send(json!({"op":"search","query":"edition144"}))).is_empty());
}

#[test]
fn directed_relationship_cannot_corroborate_itself() {
    let s = Scratch::new();
    let isolated = edge("f", "one", "two", "p", "marigold");
    s.send(json!({"op":"apply","upsert":[isolated]}));
    let query = || s.send(json!({"op":"search","query":"marigold","hops":3}));
    let single = query();
    assert_eq!(single["hits"][0]["graph"], 0.);
    assert_eq!(single["hits"][0]["hops"], 0);
    s.send(json!({"op":"apply","upsert":[edge("g","two","three","p","marigold")] }));
    let related = query();
    assert_eq!(ids(&related).len(), 2);
    assert!(
        related["hits"]
            .as_array()
            .unwrap()
            .iter()
            .all(|hit| hit["graph"].as_f64().unwrap() > 0.)
    );
}

#[test]
fn large_geometric_partition_honors_updates_and_never_exposes_other_projects() {
    let s = Scratch::new();
    let point = |k: usize, scope: &str| {
        let mut e = edge(&format!("{scope}{k}"), "circle", "radius", scope, "angle");
        let angle = (k as f64) * std::f64::consts::TAU / 2048.;
        e["vectors"] = json!([[angle.cos(), angle.sin()]]);
        e
    };
    let public: Vec<_> = (0..2048).map(|i| point(i, "p")).collect();
    let hidden: Vec<_> = (0..2048).map(|i| point(i, "h")).collect();
    s.send(json!({"op":"apply","upsert":public}));
    let search =
        || s.send(json!({"op":"search","project":"p","vector":[1.,0.],"hops":0,"limit":5}));
    let neighbors = || s.send(json!({"op":"neighbors","project":"p","id":"p0","limit":5}));
    let initial = search();
    let peers = neighbors();
    assert_eq!(ids(&initial)[0], "p0");
    assert_eq!(ids(&peers).len(), 5);
    assert!(!ids(&peers).contains(&"p0"));
    s.send(json!({"op":"apply","upsert":hidden}));
    s.send(json!({"op":"compact"}));
    assert_eq!(search(), initial);
    assert_eq!(neighbors(), peers);
    let mut changed = point(0, "p");
    changed["vectors"] = json!([[-1., 0.]]);
    s.send(json!({"op":"apply","remove":["p1","p2047"],"upsert":[changed]}));
    let after = search();
    for id in ["p0", "p1", "p2047"] {
        assert!(!ids(&after).contains(&id));
    }
    assert!(ids(&after).iter().all(|id| id.starts_with('p')));
    assert_eq!(ids(&neighbors())[0], "p1024");
    s.send(json!({"op":"compact"}));
    assert_eq!(search(), after);
    assert_eq!(ids(&neighbors())[0], "p1024");
}

#[test]
fn shared_hubs_have_less_relevance_than_specific_links_in_the_selected_project() {
    let s = Scratch::new();
    let mut public = vec![
        edge("anchor", "case", "decision", "p", "meridian"),
        edge("role", "decision", "staff", "p", "reviewer"),
        edge("evidence", "decision", "rationale", "p", "archive"),
    ];
    let mut hidden = Vec::new();
    for i in 0..25 {
        public.push(edge(
            &format!("hub{i}"),
            "staff",
            &format!("report{i}"),
            "p",
            "reviewer",
        ));
        hidden.push(edge(
            &format!("secret{i}"),
            "rationale",
            &format!("private{i}"),
            "q",
            "meridian",
        ));
    }
    s.send(json!({"op":"apply","upsert":public}));
    let ranked = || s.send(json!({"op":"search","project":"p","query":"meridian","hops":1}));
    let expected = ranked();
    assert_eq!(ids(&expected), ["anchor", "evidence", "role"]);
    s.send(json!({"op":"apply","upsert":hidden}));
    s.send(json!({"op":"compact"}));
    assert_eq!(ranked(), expected);
    let delete: Vec<_> = (0..25).map(|i| format!("hub{i}")).collect();
    s.send(json!({"op":"apply","remove":delete}));
    let after = ranked();
    assert_eq!(after["hits"][1]["graph"], after["hits"][2]["graph"]);
    s.send(json!({"op":"compact"}));
    assert_eq!(ranked(), after);
}

#[test]
fn bounded_ranking_handles_ties_and_later_field_improvements() {
    let s = Scratch::new();
    // More relationships than one score batch. Two perpendicular query
    // directions distinguish the maxima for the two classes of points.
    for group in 0..3 {
        let mut rows = vec![];
        for i in group * 3200..(group + 1) * 3200 {
            let mut row = edge(&format!("v{i:05}"), "center", "point", "p", "common");
            row["vectors"] = if i % 2 == 0 {
                json!([[0.8, 0.6]])
            } else {
                json!([[0., 1.]])
            };
            rows.push(row);
        }
        s.send(json!({"op":"apply","upsert":rows}));
    }
    s.send(json!({"op":"compact"}));
    let mut origin = edge("query", "center", "point", "p", "common");
    origin["vectors"] = json!([[1., 0.], [0., 1.]]);
    // Deletion forces every point in the affected old partition to be
    // considered even when probing a small number of nearest neighbors.
    s.send(json!({"op":"apply","remove":["v09599"],"upsert":[origin]}));
    let peers = s.send(json!({"op":"neighbors","id":"query","limit":5}));
    assert_eq!(
        ids(&peers),
        ["v00001", "v00003", "v00005", "v00007", "v00009"]
    );
    let broad = s.send(json!({"op":"search","query":"common","hops":0,"limit":5}));
    assert_eq!(
        ids(&broad),
        ["query", "v00000", "v00001", "v00002", "v00003"]
    );
}

#[test]
fn reported_cosines_match_the_full_five_by_five_geometric_maximum() {
    // Five rotations per grid point on a unit sphere. Candidate discovery
    // may be approximate, but a returned relationship score is verifiable.
    use std::f64::consts::{PI, TAU};
    let s = Scratch::new();
    let fields = |index: usize| {
        let longitude = (index % 64) as f64 * TAU / 64.;
        let latitude = ((index / 64) as f64 - 11.5) * PI / 24.;
        (0..5)
            .map(|j| {
                let angle = longitude + (j as f64) * TAU / 5.;
                [
                    latitude.cos() * angle.cos(),
                    latitude.cos() * angle.sin(),
                    latitude.sin(),
                ]
            })
            .collect::<Vec<_>>()
    };
    let mut rows = Vec::new();
    for i in 0..1536 {
        let mut row = edge(&i.to_string(), "sphere", "rotation", "p", "geometry");
        row["vectors"] = json!(fields(i));
        rows.push(row);
    }
    s.send(json!({"op":"apply","upsert":rows}));
    s.send(json!({"op":"compact"}));
    for i in [0, 171, 418, 540, 746, 1221, 1535] {
        let origin = i.to_string();
        let vectors = fields(i);
        let peers = s.send(json!({"op":"neighbors","id":origin,"limit":13}));
        assert_eq!(ids(&peers).len(), 13);
        for hit in peers["hits"].as_array().unwrap() {
            let id = hit["id"].as_str().unwrap();
            assert_ne!(id, origin);
            let other = fields(id.parse().unwrap());
            let expected = vectors
                .iter()
                .flat_map(|q| {
                    other
                        .iter()
                        .map(move |r| q.iter().zip(r).map(|(a, b)| a * b).sum::<f64>())
                })
                .fold(-1., f64::max);
            assert!((hit["semantic"].as_f64().unwrap() - expected).abs() < 1e-6);
        }
    }
}

#[test]
fn shared_status_is_not_a_relationship() {
    let s = Scratch::new();
    let mut tasks = [
        edge("a", "book", "open", "studio", "binder"),
        edge("b", "print", "open", "studio", "cotton"),
    ];
    for item in &mut tasks {
        item["object_is_value"] = json!(true);
    }
    let route = |a: &str, b: &str| s.send(json!({"op":"path","start":a,"end":b}))["path"].clone();
    s.send(json!({"op":"apply","upsert":tasks}));
    for _ in 0..2 {
        assert_eq!(route("book", "print"), json!([]));
        assert_eq!(route("book", "open"), json!(["a"]));
        assert_eq!(route("open", "print"), json!(["b"]));
        assert_eq!(
            ids(&s.send(json!({"op":"search","seeds":["book"],"hops":4}))),
            ["a"]
        );
        assert_eq!(
            ids(&s.send(json!({"op":"search","query":"binder","hops":4}))),
            ["a"]
        );
        assert_eq!(
            ids(&s.send(json!({"op":"search","seeds":["open"],"hops":1}))),
            ["a", "b"]
        );
        s.send(json!({"op":"compact"}));
    }
    let links = [
        edge("c", "book", "Mina", "studio", "editor"),
        edge("d", "Mina", "Ari", "studio", "coordinator"),
        edge("e", "Ari", "print", "studio", "proof"),
    ];
    s.send(json!({"op":"apply","upsert":links}));
    assert_eq!(route("book", "print"), json!(["c", "d", "e"]));
    s.send(json!({"op":"compact"}));
    assert_eq!(route("print", "book"), json!(["e", "d", "c"]));
}

#[test]
fn changing_only_the_value_flag_changes_traversal_and_preserves_bm25() {
    let s = Scratch::new();
    let mut rows = [
        edge("x", "work", "done", "set", "setuptools"),
        edge("y", "task", "done", "set", "setuptools paper reprint"),
    ];
    s.send(json!({"op":"apply","upsert":rows}));
    let rank = || s.send(json!({"op":"search","query":"setuptools","hops":0}));
    let route = || s.send(json!({"op":"path","start":"work","end":"task"}))["path"].clone();
    let normal = rank()["hits"].clone();
    assert_eq!(route(), json!(["x", "y"]));
    for row in &mut rows {
        row["object_is_value"] = json!(true);
    }
    s.send(json!({"op":"apply","upsert":rows}));
    assert_eq!(route(), json!([]));
    assert_eq!(rank()["hits"], normal);
    for row in &mut rows {
        row["object_is_value"] = json!(false);
    }
    s.send(json!({"op":"apply","upsert":rows}));
    assert_eq!(route(), json!(["x", "y"]));
    assert_eq!(rank()["hits"], normal);
}

#[test]
fn standalone_labels_survive_crowds_replacement_and_snapshot() {
    let db = Scratch::new();
    let mut rows: Vec<_> = (0..900)
        .map(|i| {
            edge(
                &format!("kit-{i}"),
                "kit",
                "shelf",
                "studio",
                &format!("CR-51-{i:03}"),
            )
        })
        .collect();
    rows.push(edge(
        "original",
        "owner",
        "reception",
        "studio",
        "A reference to ＣＲ－５１은 on a much longer line than nearby shelf labels.",
    ));
    rows.push(edge("other", "owner", "away", "studio", "CR_51"));
    rows.push(edge("private", "owner", "elsewhere", "archive", "CR-51"));
    db.send(json!({"op":"apply","upsert":rows}));
    let check = |label: &str| {
        db.send(json!({"op":"search","query":label,
        "project":"studio","limit":4,"hops":0}))
    };
    for _ in 0..2 {
        assert_eq!(ids(&check("cr-51")), ["original"]);
        assert_eq!(ids(&check("CR_51")), ["other"]);
        assert_eq!(ids(&check("CR-51-587")), ["kit-587"]);
        assert!(ids(&check("CR-51-999")).is_empty());
        db.send(json!({"op":"compact"}));
    }
    db.send(json!({"op":"apply","upsert":[edge("original","owner","new","studio","CR-85")],"remove":["other"]}));
    assert!(ids(&check("CR-51")).is_empty());
    assert!(ids(&check("CR_51")).is_empty());
    assert_eq!(ids(&check("CR-85")), ["original"]);
    db.send(json!({"op":"compact"}));
    assert!(ids(&check("CR-51")).is_empty());
    assert_eq!(ids(&check("CR-85")), ["original"]);
}

#[test]
fn compacted_edits_match_a_fresh_index_and_retire_every_field() {
    // Geometric fixtures test owner offsets and balanced partitioning.
    // No external model or semantic benchmark is involved.
    let revised = Scratch::new();
    let fresh = Scratch::new();
    let mut live = std::collections::BTreeMap::new();
    for i in 0..2300 {
        let id = format!("file-{i:04}");
        let project = if i < 1750 { "room" } else { "historical" };
        let mut item = edge(
            &id,
            "hub",
            &format!("n{i}"),
            project,
            &format!("Report EV-{i} from the archive, 물품과 전시장 표지판"),
        );
        let mut vector = [0.0; 8];
        vector[i % 8] = (i % 7 + 1) as f32;
        vector[(i + 2) % 8] = (i % 11 + 1) as f32;
        item["vectors"] = json!([vector, [1., 0., 0., 0., 0., 0., 0., 0.]]);
        item["object_is_value"] = json!(i % 17 == 2);
        live.insert(id, item);
    }
    let mut withdrawn = edge(
        "gone-record",
        "retired-person",
        "retired-room",
        "retired-project",
        "WITHDRAWN_WORD_271",
    );
    withdrawn["predicate"] = json!("retired_predicate");
    withdrawn["vectors"] = json!([[0., 0., 0., 3., -4., 0., 0., 0.]]);
    live.insert("gone-record".into(), withdrawn);
    let initial: Vec<_> = live.values().collect();
    revised.send(json!({"op":"apply","upsert":initial}));
    revised.send(json!({"op":"compact"}));
    let snapshot = revised.0.join("daymark-v1.snapshot");
    let old = fs::read(&snapshot).unwrap();
    let coordinate: Vec<_> = [0.6f32, -0.8]
        .into_iter()
        .flat_map(f32::to_le_bytes)
        .collect();
    assert!(old.windows(coordinate.len()).any(|part| part == coordinate));
    let deleted = ["gone-record", "file-0000", "file-1010", "file-2250"];
    revised.send(json!({"op":"apply","remove":deleted}));
    for id in deleted {
        live.remove(id);
    }
    let mut relocated = edge(
        "file-0001",
        "hub",
        "lead",
        "historical",
        "Meeting agenda transferred",
    );
    relocated["predicate"] = json!("assigned_to");
    relocated["vectors"] = json!([[0., 0., 1., 0., 0., 0., 0., 0.]]);
    let changed = [
        relocated,
        edge(
            "file-2002",
            "n5",
            "meeting",
            "room",
            "Next meeting at the east gallery",
        ),
        edge(
            "file-0007",
            "meeting",
            "Min",
            "room",
            "Meeting owner is Min",
        ),
        edge(
            "fresh-denial",
            "meeting",
            "Jo",
            "room",
            "Meeting owner is Jo",
        ),
        edge(
            "office-title",
            "n2",
            "blocked",
            "room",
            "The status should prevent traversal",
        ),
    ];
    revised.send(json!({"op":"apply","upsert":changed}));
    for item in changed {
        live.insert(item["id"].as_str().unwrap().to_owned(), item);
    }
    // The same key is replaced twice across successive generations.
    let latest = edge(
        "file-0001",
        "archive",
        "legal",
        "unfiled",
        "Contract AP_2026",
    );
    revised.send(json!({"op":"apply","upsert":[latest]}));
    live.insert("file-0001".into(), latest);
    let canonical: Vec<_> = live.values().collect();
    fresh.send(json!({"op":"apply","upsert":canonical}));
    revised.send(json!({"op":"compact"}));
    let after = fs::read(&snapshot).unwrap();
    for key in [
        "gone-record",
        "retired-person",
        "retired-room",
        "retired-project",
        "retired_predicate",
        "WITHDRAWN_WORD_271",
        "withdrawn_word_271",
        "assigned_to",
        "Meeting agenda transferred",
        "file-1010",
    ] {
        assert!(
            !after.windows(key.len()).any(|part| part == key.as_bytes()),
            "retained {key}"
        );
    }
    assert!(
        !after
            .windows(coordinate.len())
            .any(|part| part == coordinate)
    );
    for file in ["daymark-v1.log", ".daymark-v1.partial"] {
        assert!(!revised.0.join(file).exists());
    }
    for key in ["edges", "nodes", "dimensions", "vectors"] {
        assert_eq!(revised.stats()[key], fresh.stats()[key]);
    }
    let vector = [3., 1., 0., 0., 2., 0., 0., 0.];
    let queries = [
        json!({"op":"search","query":"ＥＶ－５１","hops":0}),
        json!({"op":"search","query":"EV-1010","hops":0}),
        json!({"op":"search","query":"AP_2026","project":"unfiled"}),
        json!({"op":"search","query":"표지판과 전시장","project":"room","hops":3}),
        json!({"op":"search","query":"archive","project":"historical","limit":60}),
        json!({"op":"search","query":"meeting owner","project":"room","hops":3}),
        json!({"op":"search","seeds":["hub"],"project":"room","limit":35,"hops":4}),
        json!({"op":"search","query":"archive","vector":vector,"project":"room","hops":4}),
        json!({"op":"search","vector":vector,"hops":0}),
        json!({"op":"neighbors","id":"file-0999","project":"room","limit":18}),
        json!({"op":"neighbors","id":"file-2007","project":"historical","limit":18}),
        json!({"op":"path","start":"hub","end":"Min","project":"room"}),
        json!({"op":"path","start":"hub","end":"blocked","project":"room"}),
        json!({"op":"path","start":"hub","end":"Min","project":"historical"}),
    ];
    for q in queries {
        assert_eq!(revised.send(q.clone()), fresh.send(q.clone()), "{q}");
    }
    let hits =
        revised.send(json!({"op":"search","query":"meeting owner","project":"room","hops":0}));
    let ids = ids(&hits);
    assert!(ids.contains(&"fresh-denial") && ids.contains(&"file-0007"));
    let path = revised.send(json!({"op":"path","start":"hub","end":"Min","project":"room"}));
    assert_eq!(path["path"], json!(["file-0005", "file-2002", "file-0007"]));
    assert_eq!(
        revised.send(json!({"op":"path","start":"hub","end":"blocked","project":"room"}))["path"],
        json!([])
    );
}

#[test]
fn projection_follows_selected_slots_permissions_and_live_rows() {
    let d = Scratch::new();
    let mut alpha = edge("a", "west", "north", "p", "alpha");
    alpha["vectors"] = json!([[1.0, 0.0], [0.0, 1.0]]);
    let mut beta = edge("b", "east", "north", "p", "beta");
    beta["vectors"] = json!([[0.0, -2.0]]);
    let mut hidden = edge("h", "south", "north", "secret", "hidden");
    hidden["vectors"] = json!([[0.7, 0.7]]);
    let skipped = edge("u", "none", "south", "p", "no vector");
    d.send(json!({"op":"apply","upsert":[alpha,beta,hidden,skipped]}));
    let query = json!({"op":"project","project":"p","fields":[
        {"id":"b","slot":0},{"id":"a","slot":1},{"id":"u","slot":0},
        {"id":"h","slot":0},{"id":"unknown","slot":0}
    ]});
    let compared = d.send(query.clone());
    assert_eq!(compared["ids"], json!(["a", "b"]));
    assert_eq!(compared["cosines"], json!([-1.0]));
    assert!(!compared.to_string().contains("hidden"));
    assert_eq!(compared["points"].as_array().unwrap().len(), 2);
    assert_eq!(compared["retained"], json!(1.0));
    let mut alternate = query.clone();
    alternate["fields"][1]["slot"] = json!(0);
    assert_eq!(d.send(alternate)["cosines"], json!([0.0]));
    d.send(json!({"op":"compact"}));
    assert_eq!(d.send(query.clone()), compared);
    beta["vectors"] = json!([[0., 1.]]);
    d.send(json!({"op":"apply","upsert":[beta]}));
    let repeated = d.send(query.clone());
    assert_eq!(repeated["cosines"], json!([1.0]));
    assert_eq!(repeated["retained"], json!(0.0));
    d.send(json!({"op":"apply","remove":["a"]}));
    assert_eq!(d.send(query.clone())["ids"], json!(["b"]));
    d.send(json!({"op":"compact"}));
    assert_eq!(d.send(query)["ids"], json!(["b"]));
}

#[test]
fn projection_refuses_invalid_shapes_and_overlarge_requests() {
    let d = Scratch::new();
    for fields in [
        json!([]),
        json!([{"id":"a","slot":5}]),
        json!([{"id":"a","slot":0},{"id":"a","slot":1}]),
        json!([{"id":"a","slot":0,"text":"untrusted"}]),
        json!([{"id":"","slot":0}]),
        json!(
            (0..161)
                .map(|i| json!({"id":i.to_string(),"slot":0}))
                .collect::<Vec<_>>()
        ),
    ] {
        d.rejected(json!({"op":"project","fields":fields}));
    }
}

#[test]
fn example_search_respects_field_order_scope_and_replacements() {
    let dir = Scratch::new();
    let row = |name: &str, project: &str, vectors: Value| {
        let mut item = edge(name, name, "end", project, "phrase");
        item["vectors"] = vectors;
        item
    };
    dir.send(json!({"op":"apply","upsert":[
        row("a","p",json!([[0.,1.],[1.,0.]])), row("b","p",json!([[0.,1.]])),
        row("hidden","private",json!([[1.,0.]])), row("c","p",json!([[0.,1.],[3.,4.],[-1.,0.]])),
        row("d","p",json!([[0.5, -0.5]]))
    ]}));
    let request = json!({"op":"examples","project":"p","toward":{"id":"a","slot":1},"away":{"id":"b","slot":0}});
    let result = dir.send(request.clone());
    assert_eq!(result["agreement"], 0.);
    let visible = result["candidates"].as_array().unwrap();
    assert_eq!(visible.len(), 2);
    let c = visible.iter().find(|x| x["id"] == "c").unwrap();
    assert_eq!(c["scores"][0], json!([0., 1.]));
    assert_eq!(c["scores"][2], json!([-1., 0.]));
    assert!((c["scores"][1][0].as_f64().unwrap() - 0.6).abs() < 1e-6);
    assert!((c["scores"][1][1].as_f64().unwrap() - 0.8).abs() < 1e-6);
    let mut missing = request.clone();
    missing["toward"]["slot"] = json!(3);
    assert_eq!(dir.send(missing.clone())["candidates"], json!([]));
    missing["toward"]["slot"] = json!(5);
    dir.rejected(missing);
    let mut denied = request.clone();
    denied["toward"] = json!({"id":"hidden","slot":0});
    assert_eq!(dir.send(denied)["candidates"], json!([]));
    let mut duplicate = request.clone();
    duplicate["away"]["id"] = json!("a");
    dir.rejected(duplicate);
    dir.send(json!({"op":"apply","remove":["c"],"upsert":[row("d","p",json!([[0.,-1.]]))]}));
    let updated = dir.send(request.clone());
    assert_eq!(
        updated["candidates"],
        json!([{"id":"d","scores":[[0.,-1.]]}])
    );
    dir.send(json!({"op":"compact"}));
    assert_eq!(dir.send(request.clone()), updated);
    dir.send(json!({"op":"apply","remove":["a"]}));
    assert_eq!(dir.send(request)["candidates"], json!([]));
}

#[test]
fn evidence_check_is_stateless_bounded_and_never_echoes_input() {
    let root = Scratch::new();
    let mut request = json!({
        "op": "check_evidence",
        "question": "When do we return unit TX-33?",
        "claim": "Friday.",
        "quotes": ["TX-33은 금요일에 반납한다."]
    });
    let call = |request: &Value| ffi(&serde_json::to_vec(request).unwrap());
    let result = call(&request);
    assert_eq!(result["ok"], true, "{result}");
    assert_eq!(result["issues"], json!([]));
    assert_eq!(result["is_direct"], false);
    assert_eq!(result["cautions"], json!(["coverage", "crossLanguage"]));
    assert_eq!(call(&json!({"op":"stats"}))["ok"], false);
    request["root"] = json!(root.0);
    request["passages"] = json!(["PRIVATE_CODE"]);
    assert_eq!(call(&request)["issues"], json!(["quote"]));
    for (key, last) in [
        ("quotes", json!([])),
        ("quotes", json!(vec!["x"; 9])),
        ("passages", json!(["A", "B"])),
        ("passages", json!(["x".repeat(16_385)])),
        ("question", json!("x".repeat(8193))),
        ("claim", json!("x".repeat(8193))),
        ("claim", json!("\0")),
        ("claim", json!("  ")),
        ("other", json!(false)),
    ] {
        let mut invalid = request.clone();
        invalid[key] = last;
        let rejected = call(&invalid);
        assert_eq!(rejected["ok"], false, "{key} {rejected}");
        for secret in ["TX-33", "PRIVATE_CODE", "Friday"] {
            assert!(!rejected.to_string().contains(secret));
        }
    }
    assert!(fs::read_dir(&root.0).unwrap().next().is_none());
}
