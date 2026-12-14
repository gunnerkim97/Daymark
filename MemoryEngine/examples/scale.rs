//! Reproducible work-record workload. No user database, model or external
//! service. All timings include opening the index and the interprocess lock.
//! The typed Rust entry point excludes FFI JSON serialization overhead.
use daymark_memory::{Edge, Operation, Output, execute};
use serde_json::{Value, json};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::time::Instant;
use std::{env, fs};

type Measurements = Result<Value, Box<dyn std::error::Error>>;

struct Fixture(PathBuf);
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn peak() -> f64 {
    let mut r = std::mem::MaybeUninit::<libc::rusage>::uninit();
    // SAFETY: getrusage initializes the output before a successful return.
    let rss = unsafe {
        assert_eq!(libc::getrusage(libc::RUSAGE_SELF, r.as_mut_ptr()), 0);
        r.assume_init().ru_maxrss as f64
    };
    if cfg!(target_os = "macos") {
        rss / 1_048_576.
    } else {
        rss / 1024.
    }
}

const COUNT: usize = 32;
fn times(mut run: impl FnMut(usize)) -> Value {
    let mut us = Vec::new();
    for i in 0..COUNT {
        let now = Instant::now();
        run(i);
        us.push(now.elapsed().as_micros() as u64);
    }
    us.sort_unstable();
    json!({"samples":COUNT,"p50_us":us[15],"p95_us":us[30],"max_us":us[31]})
}

fn project(g: usize) -> String {
    format!("project-{:02}", g % 24)
}
fn node(g: usize, n: usize) -> String {
    format!("episode-{g:06}-entity-{n}")
}

fn record(i: usize) -> Edge {
    let g = i / 10;
    let j = i % 10;
    let choices = [
        "Seoul field interview",
        "north path photo essay",
        "December release",
        "winter typography review",
        "archive import",
        "oral history transcript",
        "new customer handoff",
        "budget comparison",
    ];
    let (predicate, text) = [
        (
            "collects",
            "The editor selected three independent sources for the next proof revision.",
        ),
        (
            "supports",
            "The draft decision cites the interview summary and the earlier table.",
        ),
        (
            "uses",
            "The team chose SQLite so the project can be opened offline.",
        ),
        (
            "supersedes",
            "This version replaces a plan that required a persistent network connection.",
        ),
        (
            "requires",
            "The next review needs an English and Korean caption check.",
        ),
        (
            "tested_with",
            "Completed a handoff test while the client was offline.",
        ),
        (
            "blocked_by",
            "The resulting checklist still lacks the original interview date.",
        ),
        (
            "assigned_to",
            "사진 설명문과 표를 검토하고 일정 조정 사항을 전달합니다.",
        ),
        (
            "follow_up",
            "Ask the editor to confirm the new version before the afternoon meeting.",
        ),
        (
            "part_of",
            "Carry the open question into the next project handoff.",
        ),
    ][j];
    Edge {
        id: format!("e{i:07}"),
        subject: node(g, j),
        predicate: predicate.to_string(),
        object_is_value: false,
        object: if j == 9 { project(g) } else { node(g, j + 1) },
        project: project(g),
        text: format!("folio{i:07} {}. {text}", choices[g % choices.len()]),
        vectors: vec![],
    }
}

fn search(path: &Path, q: &str, p: &str, hops: usize) -> Vec<daymark_memory::Hit> {
    let op = Operation::Search {
        query: q.to_string(),
        project: p.to_string(),
        hops,
        vector: vec![],
        seeds: vec![],
        limit: 10,
    };
    let Output::Hits { hits } = execute(path, op).unwrap() else {
        unreachable!()
    };
    hits
}

fn reads(path: &Path, n: usize) -> Measurements {
    let start = Instant::now();
    let first = search(path, "folio0000000", "", 0);
    let cold = start.elapsed();
    assert_eq!(first[0].id, "e0000000");
    let rare = times(|k| {
        let i = k * 10007 % n;
        let hits = search(path, &format!("folio{i:07}"), "", 0);
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].id, format!("e{i:07}"));
    });
    let scoped = times(|k| {
        let hits = search(path, "검토", &project(k), 0);
        assert_eq!(hits.len(), 10);
        for h in hits {
            let i: usize = h.id[1..].parse().unwrap();
            assert_eq!(i % 10, 7);
            assert_eq!(i / 10 % 24, k % 24);
        }
    });
    let graph = times(|k| {
        let i = k * 100070 % n;
        let hits = search(path, &format!("folio{i:07}"), &project(i / 10), 3);
        assert_eq!(hits.len(), 4);
        for (j, hit) in hits.iter().enumerate() {
            assert_eq!(hit.id, format!("e{:07}", i + j));
            assert_eq!(hit.hops, j as u32);
        }
    });
    let route = times(|k| {
        let g = (k * 137) % (n / 10);
        let op = Operation::Path {
            start: node(g, 0),
            end: node(g, 4),
            project: project(g),
            hops: 4,
            forward_only: false,
            exclude: vec![],
        };
        let Output::Path { path } = execute(path, op).unwrap() else {
            unreachable!()
        };
        assert_eq!(path.len(), 4);
    });
    let broad = times(|_| {
        let hits = search(path, "handoff", "", 0);
        assert_eq!(hits.len(), 10);
    });
    Ok(json!({"cold_verified_search_ms":cold.as_secs_f64()*1000.,
        "peak_reader_rss_mib":peak(),"rare":rare,"scoped_korean":scoped,
        "three_hops":graph,"path_four":route,"common":broad}))
}

fn benchmark(n: usize) -> Measurements {
    let path = env::temp_dir().join(format!("daymark-scale-{}-{n}", std::process::id()));
    fs::DirBuilder::new().mode(0o700).create(&path)?;
    let _cleanup = Fixture(path.clone());
    let build = Instant::now();
    let mut source_bytes = 0usize;
    for start in (0..n).step_by(10_000) {
        let upsert: Vec<_> = (start..(start + 10_000).min(n)).map(record).collect();
        source_bytes += upsert.iter().map(|v| v.text.len()).sum::<usize>();
        execute(
            &path,
            Operation::Apply {
                upsert,
                remove: Vec::new(),
            },
        )?;
    }
    let ingestion = build.elapsed();
    let pack = Instant::now();
    execute(&path, Operation::Compact {})?;
    let compact = pack.elapsed();
    let writer_peak = peak();
    let child = std::process::Command::new(env::current_exe()?)
        .arg("read-only")
        .arg(n.to_string())
        .arg(&path)
        .output()?;
    if !child.status.success() {
        return Err(String::from_utf8_lossy(&child.stderr).to_string().into());
    }
    let measurements: Value = serde_json::from_slice(&child.stdout)?;
    let Output::Stats(stats) = execute(&path, Operation::Stats {})? else {
        unreachable!()
    };
    assert_eq!(stats.edges, n as u64);
    assert_eq!(stats.nodes, n as u64 + 24);
    assert_eq!(stats.vectors, 0);
    assert_eq!(stats.journal_bytes, 0);
    let delta = times(|k| {
        let mut row = record(k);
        row.text.push_str(" New source reviewed.");
        execute(
            &path,
            Operation::Apply {
                upsert: vec![row],
                remove: vec![],
            },
        )
        .unwrap();
    });
    Ok(
        json!({"ingest_s":ingestion.as_secs_f64(),"compact_s":compact.as_secs_f64(),
        "text_bytes":source_bytes,"peak_writer_rss_mib":writer_peak,"stats":stats,
        "reads":measurements,"incremental_single_replace":delta}),
    )
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = env::args_os().skip(1);
    let first = args.next().ok_or("Use 10000, 100000 or 1000000.")?;
    let reading = first == "read-only";
    let size = if reading { args.next().unwrap() } else { first };
    let n = size.to_str().unwrap().parse::<usize>()?;
    if ![10_000, 100_000, 1_000_000].contains(&n) {
        return Err("Unsupported fixture size.".into());
    }
    let result = if reading {
        let path = PathBuf::from(args.next().unwrap());
        if !path.starts_with(env::temp_dir())
            || !path
                .file_name()
                .unwrap()
                .to_string_lossy()
                .starts_with("daymark-scale-")
        {
            return Err("Use the generated fixture directory.".into());
        }
        reads(&path, n)?
    } else {
        benchmark(n)?
    };
    println!("{}", serde_json::to_string_pretty(&result)?);
    Ok(())
}
