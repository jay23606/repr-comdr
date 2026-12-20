//! Resistive network of the board: nets are nodes, parts are resistances
//! between them. First piece of the component-level circuit model (roadmap
//! step 2, see docs/architecture.md): it answers what an ohmmeter shows
//! between two nets of an unpowered board.
//!
//! The solver is plain nodal analysis: inject 1 A into one node, hold the
//! other at 0 V, solve the conductance matrix (dense Gaussian elimination;
//! a board has at most a few hundred nets) and read the voltage back.

use std::collections::{BinaryHeap, HashMap};

/// Lowest resistance an element gets, so that shorts stay solvable.
pub const MIN_OHMS: f32 = 1e-3;
/// Over-range of a typical handheld DMM (20 MΩ range).
pub const OVER_RANGE_OHMS: f32 = 20e6;

/// One resistance between two nets.
#[derive(Debug, Clone, PartialEq)]
pub struct Element {
    pub a: String,
    pub b: String,
    pub ohms: f32,
    /// Part the resistance belongs to (for explanations and tests).
    pub part: String,
}

/// A semiconductor junction (diode, transistor B-E / B-C) as the diode test
/// of a multimeter sees it: it conducts from anode to cathode once the
/// test current has built up `vf` across it.
#[derive(Debug, Clone, PartialEq)]
pub struct Junction {
    pub anode: String,
    pub cathode: String,
    /// Forward voltage at the meter's test current (~1 mA).
    pub vf: f32,
    pub part: String,
}

/// Test current of a DMM diode range.
pub const DIODE_TEST_AMPS: f32 = 1e-3;
/// Highest voltage the diode range shows; more reads "OL".
pub const DIODE_OVER_RANGE_V: f32 = 2.0;

/// Diode-test reading with the red probe on `red` and the black one on
/// `black`, in volts; `None` is "OL".
///
/// Model: the meter pushes 1 mA. A purely resistive path reads I*R (taken
/// from the full nodal solution, so parallel paths count). A path through
/// junctions reads the lowest sum of forward drops and I*R of the
/// resistors along it (shortest path; parallel branches beside it are
/// ignored, a fair approximation as long as one junction path dominates).
pub fn diode_reading(
    elements: &[Element],
    junctions: &[Junction],
    red: &str,
    black: &str,
) -> Option<f32> {
    if red == black {
        return Some(0.0);
    }
    let resistive = Network::new(elements)
        .resistance(red, black)
        .map(|r| r * DIODE_TEST_AMPS);
    // Dijkstra over nets: resistors both ways, junctions anode -> cathode.
    let mut adj: HashMap<&str, Vec<(&str, f32)>> = HashMap::new();
    for e in elements {
        let drop = e.ohms.max(0.0) * DIODE_TEST_AMPS;
        adj.entry(&e.a).or_default().push((&e.b, drop));
        adj.entry(&e.b).or_default().push((&e.a, drop));
    }
    for j in junctions {
        adj.entry(&j.anode).or_default().push((&j.cathode, j.vf));
    }
    #[derive(PartialEq)]
    struct Item<'a>(f32, &'a str);
    impl Eq for Item<'_> {}
    impl Ord for Item<'_> {
        fn cmp(&self, o: &Self) -> std::cmp::Ordering {
            o.0.total_cmp(&self.0) // min-heap
        }
    }
    impl PartialOrd for Item<'_> {
        fn partial_cmp(&self, o: &Self) -> Option<std::cmp::Ordering> {
            Some(self.cmp(o))
        }
    }
    let mut best: HashMap<&str, f32> = HashMap::from([(red, 0.0)]);
    let mut heap = BinaryHeap::from([Item(0.0, red)]);
    let mut through_junction = None;
    while let Some(Item(d, n)) = heap.pop() {
        if d > best.get(n).copied().unwrap_or(f32::MAX) || d > DIODE_OVER_RANGE_V {
            continue;
        }
        if n == black {
            through_junction = Some(d);
            break;
        }
        for &(m, w) in adj.get(n).map(Vec::as_slice).unwrap_or(&[]) {
            let nd = d + w;
            if nd < best.get(m).copied().unwrap_or(f32::MAX) {
                best.insert(m, nd);
                heap.push(Item(nd, m));
            }
        }
    }
    let v = match (resistive, through_junction) {
        (Some(a), Some(b)) => a.min(b),
        (a, b) => a.or(b)?,
    };
    (v <= DIODE_OVER_RANGE_V).then_some(v)
}

#[derive(Debug, Default)]
pub struct Network {
    nodes: HashMap<String, usize>,
    /// (node a, node b, conductance in siemens)
    edges: Vec<(usize, usize, f64)>,
}

impl Network {
    pub fn new(elements: &[Element]) -> Self {
        let mut n = Network::default();
        for e in elements {
            if e.a == e.b {
                continue;
            }
            let a = n.node(&e.a);
            let b = n.node(&e.b);
            n.edges.push((a, b, 1.0 / f64::from(e.ohms.max(MIN_OHMS))));
        }
        n
    }

    fn node(&mut self, name: &str) -> usize {
        let next = self.nodes.len();
        *self.nodes.entry(name.to_string()).or_insert(next)
    }

    /// Resistance between two nets, or `None` when they are not connected
    /// (or only through more than the meter's range).
    pub fn resistance(&self, from: &str, to: &str) -> Option<f32> {
        if from == to {
            return Some(0.0);
        }
        let (&a, &b) = (self.nodes.get(from)?, self.nodes.get(to)?);
        // Nodes reachable from `a`; only those enter the matrix, so floating
        // islands do not make it singular.
        let reach = self.reachable(a);
        if !reach[b] {
            return None;
        }
        // Unknowns: every reachable node except `b` (held at 0 V).
        let mut index = vec![usize::MAX; self.nodes.len()];
        let mut k = 0;
        for (i, r) in reach.iter().enumerate() {
            if *r && i != b {
                index[i] = k;
                k += 1;
            }
        }
        let mut g = vec![vec![0.0f64; k + 1]; k]; // augmented [G | I]
        for &(x, y, s) in &self.edges {
            if !reach[x] {
                continue;
            }
            let (ix, iy) = (index[x], index[y]);
            if ix != usize::MAX {
                g[ix][ix] += s;
            }
            if iy != usize::MAX {
                g[iy][iy] += s;
            }
            if ix != usize::MAX && iy != usize::MAX {
                g[ix][iy] -= s;
                g[iy][ix] -= s;
            }
        }
        g[index[a]][k] = 1.0;
        let v = solve(g)?;
        let ohms = v[index[a]] as f32;
        (ohms.is_finite() && ohms <= OVER_RANGE_OHMS).then_some(ohms.max(0.0))
    }

    fn reachable(&self, start: usize) -> Vec<bool> {
        let mut seen = vec![false; self.nodes.len()];
        let mut stack = vec![start];
        seen[start] = true;
        while let Some(n) = stack.pop() {
            for &(x, y, _) in &self.edges {
                let other = if x == n {
                    y
                } else if y == n {
                    x
                } else {
                    continue;
                };
                if !seen[other] {
                    seen[other] = true;
                    stack.push(other);
                }
            }
        }
        seen
    }
}

/// Gaussian elimination with partial pivoting on an augmented matrix.
fn solve(mut m: Vec<Vec<f64>>) -> Option<Vec<f64>> {
    let n = m.len();
    for col in 0..n {
        let piv = (col..n).max_by(|&i, &j| m[i][col].abs().total_cmp(&m[j][col].abs()))?;
        if m[piv][col].abs() < 1e-18 {
            return None;
        }
        m.swap(col, piv);
        let (top, rest) = m.split_at_mut(col + 1);
        let pivot = &top[col];
        for r in rest {
            let f = r[col] / pivot[col];
            if f != 0.0 {
                for (x, p) in r[col..].iter_mut().zip(&pivot[col..]) {
                    *x -= f * p;
                }
            }
        }
    }
    let mut x = vec![0.0; n];
    for row in (0..n).rev() {
        let s: f64 = (row + 1..n).map(|c| m[row][c] * x[c]).sum();
        x[row] = (m[row][n] - s) / m[row][row];
    }
    Some(x)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn el(a: &str, b: &str, ohms: f32) -> Element {
        Element {
            a: a.into(),
            b: b.into(),
            ohms,
            part: format!("{a}-{b}"),
        }
    }

    fn close(x: Option<f32>, want: f32) -> bool {
        x.is_some_and(|x| (x - want).abs() <= want * 1e-4 + 1e-3)
    }

    #[test]
    fn series_and_parallel() {
        let n = Network::new(&[el("A", "B", 100.0), el("B", "C", 200.0)]);
        assert!(close(n.resistance("A", "C"), 300.0));
        assert!(close(n.resistance("C", "A"), 300.0));
        let n = Network::new(&[el("A", "B", 100.0), el("A", "B", 100.0)]);
        assert!(close(n.resistance("A", "B"), 50.0));
    }

    #[test]
    fn bridge_with_floating_island() {
        // Wheatstone bridge, balanced: the middle resistor carries nothing.
        let n = Network::new(&[
            el("T", "L", 100.0),
            el("T", "R", 100.0),
            el("L", "B", 100.0),
            el("R", "B", 100.0),
            el("L", "R", 1.0),
            el("X", "Y", 5.0),
        ]);
        assert!(close(n.resistance("T", "B"), 100.0));
        assert_eq!(n.resistance("T", "X"), None);
        assert_eq!(n.resistance("T", "nowhere"), None);
    }

    #[test]
    fn shorts_and_over_range() {
        let n = Network::new(&[el("A", "B", 0.0), el("B", "C", 50e6)]);
        assert!(n.resistance("A", "B").unwrap() < 0.01);
        assert_eq!(n.resistance("A", "C"), None);
    }

    fn jn(a: &str, k: &str, vf: f32) -> Junction {
        Junction {
            anode: a.into(),
            cathode: k.into(),
            vf,
            part: format!("{a}>{k}"),
        }
    }

    #[test]
    fn diode_test_forward_reverse_and_resistors() {
        let j = [jn("A", "K", 0.6)];
        assert!(close(diode_reading(&[], &j, "A", "K"), 0.6));
        assert_eq!(diode_reading(&[], &j, "K", "A"), None);
        // Series resistor adds I*R: 1 k at 1 mA = 1 V.
        let e = [el("K", "G", 1000.0)];
        assert!(close(diode_reading(&e, &j, "A", "G"), 1.6));
        // Two junctions in series (transistor C-B-E is not a path).
        let q = [jn("B", "E", 0.65), jn("B", "C", 0.6)];
        assert_eq!(diode_reading(&[], &q, "C", "E"), None);
        // Low resistance in parallel reads I*R; 10 k reads OL.
        assert!(close(
            diode_reading(&[el("A", "K", 330.0)], &j, "K", "A"),
            0.33
        ));
        assert_eq!(diode_reading(&[el("X", "Y", 10e3)], &[], "X", "Y"), None);
        // A short reads ~0.
        assert!(diode_reading(&[el("A", "K", 0.3)], &j, "A", "K").unwrap() < 0.01);
    }
}
