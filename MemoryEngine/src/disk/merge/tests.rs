//! Compare every serialized column with the reference full analysis.
//! Coordinates exercise storage and geometry only.
use super::*;
use crate::Edge;
use crate::disk::Kind;
use crate::view::Visibility;

fn encode(build: &Build, generation: u64, kind: Kind) -> Vec<u8> {
    let mut bytes = Vec::new();
    build.write_to(&mut bytes, generation, kind).unwrap();
    bytes
}

fn compare(frames: Vec<Frame<'_>>) -> Build {
    let live = Visibility::derive(&frames).unwrap();
    let view = View {
        frames,
        live: &live,
    };
    let mut rows = view.rows_from(0);
    rows.sort_unstable_by(|a, b| a.id.cmp(b.id));
    let reference = Build::from_rows(live.stats.dimensions, &rows, &[]).unwrap();
    let merged = Build::compact(&view).unwrap();
    for (i, (a, b)) in merged.columns().iter().zip(reference.columns()).enumerate() {
        assert_eq!(a.len(), b.len(), "column {i}");
        if let Some(byte) = a.iter().zip(b).position(|(a, b)| *a != *b) {
            panic!("column {i} differs at byte {byte}");
        }
    }
    merged
}

fn sample(i: usize, pass: usize) -> Edge {
    let x = i + pass;
    let captions = [
        "DK-51 labels",
        "도착 회의실에 새 표지판",
        "café 공사",
        "en dash and _",
    ];
    let project = ["", "visitor", "studios", "서울"][x % 4];
    let subject = format!("worker-{:03}", x % 11);
    Edge {
        id: format!("proof-{i:05}"),
        object: if x % 13 == 7 {
            subject.clone()
        } else {
            format!("linked-{}", x % 53)
        },
        subject,
        project: project.into(),
        predicate: format!("owned_by_{}", x % 7),
        object_is_value: x % 9 == 3,
        text: format!("{} PR-{x:03}", captions[x % 4]),
        vectors: (0..x % 6)
            .map(|j| {
                let mut v = vec![0.; 4];
                v[(i + j) % 4] = 1.;
                v
            })
            .collect(),
    }
}

fn build(width: u32, edges: &[Edge], removed: &[&str]) -> Build {
    let rows: Vec<_> = edges.iter().map(super::super::Row::from).collect();
    Build::from_rows(width, &rows, removed).unwrap()
}

#[test]
fn snapshot_and_many_journals_match_full_analysis_in_every_column() {
    let base: Vec<_> = (0..1800).map(|i| sample(i, 0)).collect();
    let mut encoded = vec![encode(&build(4, &base, &[]), 1, Kind::Snapshot)];
    for pass in 1..18 {
        let changed: Vec<_> = (0..2000)
            .filter(|i| (i * 17 + pass) % 19 < 3)
            .map(|i| sample(i, pass))
            .collect();
        let deleted: Vec<_> = (0..2000)
            .filter(|i| (i * 17 + pass) % 19 == 5)
            .map(|i| format!("proof-{i:05}"))
            .collect();
        let refs: Vec<_> = deleted.iter().map(|s| s.as_str()).collect();
        encoded.push(encode(
            &build(4, &changed, &refs),
            pass as u64 + 1,
            Kind::Delta,
        ));
        let frames = encoded
            .iter()
            .map(|bytes| Frame::read(bytes, true).unwrap())
            .collect();
        compare(frames);
    }
}

#[test]
fn removing_all_preserves_width_and_no_dictionary_strings() {
    let row = sample(1, 0);
    let source = encode(
        &build(4, std::slice::from_ref(&row), &[]),
        1,
        Kind::Snapshot,
    );
    let removed = encode(&build(4, &[], &[&row.id]), 2, Kind::Delta);
    let empty = compare(vec![
        Frame::read(&source, true).unwrap(),
        Frame::read(&removed, true).unwrap(),
    ]);
    assert_eq!(empty.width, 4);
    assert!(empty.columns().iter().all(|c| c.is_empty()));
}

#[test]
fn reactivation_after_removal_and_dimension_change_from_zero() {
    let mut row = sample(23, 0);
    row.vectors.clear();
    let source = encode(
        &build(0, std::slice::from_ref(&row), &[]),
        1,
        Kind::Snapshot,
    );
    let deleted = encode(&build(0, &[], &[&row.id]), 2, Kind::Delta);
    let fresh = encode(
        &build(4, &[sample(23, 1), sample(38, 1)], &[]),
        3,
        Kind::Delta,
    );
    let result = compare(vec![
        Frame::read(&source, true).unwrap(),
        Frame::read(&deleted, true).unwrap(),
        Frame::read(&fresh, true).unwrap(),
    ]);
    assert_eq!(result.width, 4);
    assert!(!result.owners.is_empty());
}

#[test]
fn older_analysis_in_one_frame_rebuilds_tokens_for_the_whole_merge() {
    // Build an older-compatible frame with only the component tokens.
    // Its source is then restored to the original hyphenated spelling.
    let mut row = sample(0, 0);
    row.text = "AB 9271".into();
    let mut legacy = build(0, &[row], &[]);
    legacy.blob[1] = b'X';
    let token = legacy.edges[0].text.offset as usize;
    legacy.blob[token + 2] = b'-';
    let source = encode(&legacy, 1, Kind::Snapshot);
    let first = Frame::read(&source, true).unwrap();
    assert!(first.postings("ab-9271").is_empty());
    let newer = encode(&build(4, &[sample(22, 0)], &[]), 2, Kind::Delta);
    let merged = compare(vec![first, Frame::read(&newer, true).unwrap()]);
    let replacement = encode(&merged, 3, Kind::Snapshot);
    let verified = Frame::read(&replacement, true).unwrap();
    assert_eq!(verified.postings("ab-9271").len(), 1);
    assert!(verified.blob.starts_with(lexical::TAG));
}

#[test]
fn pending_delta_interleaves_common_postings_and_removes_hidden_ids() {
    // Entries in the two small runs land before, inside and after the
    // original posting list. Several migrate between projects.
    let make = |i: usize, pass: usize| {
        let mut row = sample(i, pass);
        row.text = format!("common common label-{i} pass-{pass}");
        row
    };
    let base: Vec<_> = (1..800).map(|i| make(i, 0)).collect();
    let snapshot = encode(&build(4, &base, &[]), 1, Kind::Snapshot);
    let delta = encode(
        &build(
            4,
            &[make(2, 1), make(400, 1), make(601, 1)],
            &["proof-00250"],
        ),
        2,
        Kind::Delta,
    );
    let edits = [make(0, 4), make(400, 2), make(800, 3)];
    let pending = build(4, &edits, &["proof-00002", "proof-00799"]);
    let journal = encode(&pending, 3, Kind::Delta);
    let read = || {
        vec![
            Frame::read(&snapshot, true).unwrap(),
            Frame::read(&delta, true).unwrap(),
        ]
    };
    let mut complete = read();
    complete.push(Frame::read(&journal, true).unwrap());
    let reference = compare(complete);
    let automatic = pending.compact_with(read(), 3).unwrap();
    let bytes = encode(&automatic, 3, Kind::Snapshot);
    assert_eq!(bytes, encode(&reference, 3, Kind::Snapshot));
    let frame = Frame::read(&bytes, true).unwrap();
    assert_eq!(frame.postings("common").len(), 798);
    assert!(frame.postings("common").iter().all(|p| p.frequency == 2));
    for removed in ["proof-00002", "proof-00250", "proof-00799"] {
        assert_eq!(frame.edge(removed), None);
    }
}
