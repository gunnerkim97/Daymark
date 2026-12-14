//! Lock and visibility exercise. Three fresh reader processes repeatedly
//! observe a two-row revision while a fourth process commits replacements.
use daymark_memory::{Edge, Operation, Output, execute};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};
use std::{env, fs, thread};

type Check<T> = Result<T, Box<dyn std::error::Error>>;
const UPDATES: usize = 64;
const CLIENTS: usize = 3;

struct Scratch(PathBuf);
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn latency(mut micros: Vec<u128>) -> Value {
    micros.sort_unstable();
    let n = micros.len();
    let percentile = |p: usize| micros[(n * p).div_ceil(100) - 1];
    json!({"samples":n,"p50_us":percentile(50),"p95_us":percentile(95),
           "p99_us":percentile(99),"max_us":micros.last().unwrap()})
}

fn inspect(path: &Path) -> Check<usize> {
    let Output::Hits { hits } = execute(
        path,
        Operation::Search {
            query: "committed".into(),
            project: "review".into(),
            limit: 3,
            hops: 0,
            vector: vec![],
            seeds: vec![],
        },
    )?
    else {
        return Err("Expected a hit list.".into());
    };
    assert_eq!(hits.len(), 2);
    let epoch = |id: &str| id.split('-').nth(1).unwrap().parse::<usize>().unwrap();
    let seen = epoch(&hits[0].id);
    assert_eq!(epoch(&hits[1].id), seen);
    assert_ne!(hits[0].id, hits[1].id);
    Ok(seen)
}

fn observe(path: &Path) -> Check<Value> {
    if !path.starts_with(env::temp_dir())
        || !path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .starts_with("daymark-contend-")
    {
        return Err("Use only the generated temporary index.".into());
    }
    let first = Instant::now();
    let mut previous = inspect(path)?;
    assert_eq!(previous, 0);
    let cold = first.elapsed().as_micros();
    // The parent consumes one byte from each child before the first write.
    std::io::stdout().write_all(b"R")?;
    std::io::stdout().flush()?;
    let mut observed = 1;
    let mut timings = Vec::new();
    while previous < UPDATES {
        if first.elapsed() > Duration::from_secs(30) {
            return Err("Timed out while observing commits.".into());
        }
        let start = Instant::now();
        let seen = inspect(path)?;
        timings.push(start.elapsed().as_micros());
        assert!(seen >= previous);
        observed += usize::from(seen != previous);
        previous = seen;
        thread::sleep(Duration::from_millis(1));
    }
    Ok(
        json!({"verified_open_us":cold,"distinct_generations_seen":observed,
              "lock_and_search":latency(timings)}),
    )
}

fn pair(epoch: usize) -> Vec<Edge> {
    ["one", "two"]
        .into_iter()
        .map(|name| Edge {
            id: format!("revision-{epoch}-{name}"),
            subject: "report".into(),
            predicate: "references".into(),
            object_is_value: false,
            object: name.into(),
            project: "review".into(),
            text: "Committed source pair.".into(),
            vectors: vec![],
        })
        .collect()
}

fn exercise() -> Check<Value> {
    let path = env::temp_dir().join(format!("daymark-contend-{}", std::process::id()));
    fs::DirBuilder::new().mode(0o700).create(&path)?;
    let _cleanup = Scratch(path.clone());
    let mut upsert = pair(0);
    upsert.extend((0..99_998).map(|i| Edge {
        id: format!("base-{i}"),
        subject: format!("note-{i}"),
        predicate: "belongs_to".into(),
        object_is_value: false,
        object: format!("archive-{}", i % 17),
        project: "archive".into(),
        text: "Editorial proof review.".into(),
        vectors: vec![],
    }));
    execute(
        &path,
        Operation::Apply {
            upsert,
            remove: vec![],
        },
    )?;
    execute(&path, Operation::Compact {})?;
    let mut children = vec![];
    for _ in 0..CLIENTS {
        children.push(
            Command::new(env::current_exe()?)
                .arg("observe")
                .arg(&path)
                .stdout(Stdio::piped())
                .spawn()?,
        );
    }
    for child in &mut children {
        let mut ready = [0];
        child.stdout.as_mut().unwrap().read_exact(&mut ready)?;
        assert_eq!(ready[0], b'R');
    }
    let start = Instant::now();
    let mut durations = vec![];
    for epoch in 1..=UPDATES {
        let remove = pair(epoch - 1).into_iter().map(|r| r.id).collect();
        let upsert = pair(epoch);
        let begin = Instant::now();
        execute(&path, Operation::Apply { upsert, remove })?;
        durations.push(begin.elapsed().as_micros());
        thread::sleep(Duration::from_millis(1));
    }
    let write_window = start.elapsed().as_millis();
    let mut reports = Vec::<Value>::new();
    for child in children {
        let output = child.wait_with_output()?;
        if !output.status.success() {
            return Err("Reader did not verify the final state.".into());
        }
        reports.push(serde_json::from_slice(&output.stdout)?);
    }
    assert_eq!(inspect(&path)?, UPDATES);
    Ok(
        json!({"background_edges":99_998,"updates":UPDATES,"write_window_ms":write_window,
              "reader_processes":reports,"writer_lock_and_apply":latency(durations)}),
    )
}

fn main() -> Check<()> {
    let mut args = env::args_os().skip(1);
    let result = match args.next() {
        None => exercise()?,
        Some(mode) if mode == "observe" => {
            observe(&PathBuf::from(args.next().ok_or("Missing scratch path.")?))?
        }
        _ => return Err("Run the example without arguments.".into()),
    };
    println!("{}", serde_json::to_string_pretty(&result)?);
    Ok(())
}
