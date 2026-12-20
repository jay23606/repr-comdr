//! Documentation links (datasheets, schematics, reference pages) shown in the
//! game next to each part. Links only: see the header of `data/docs.toml`.

use serde::Deserialize;

use crate::board::ComponentDef;

pub const DOCS_TOML: &str = include_str!("../data/docs.toml");

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct DocLink {
    pub title: String,
    pub kind: String,
    pub url: String,
}

#[derive(Debug, Clone, Deserialize)]
struct PartDocs {
    #[serde(rename = "match")]
    patterns: Vec<String>,
    links: Vec<DocLink>,
}

#[derive(Debug, Clone, Deserialize)]
struct BoardDoc {
    board: String,
    #[serde(flatten)]
    link: DocLink,
}

#[derive(Debug, Clone, Deserialize)]
pub struct DocIndex {
    #[serde(default)]
    board: Vec<BoardDoc>,
    #[serde(default)]
    parts: Vec<PartDocs>,
}

impl DocIndex {
    pub fn from_toml(src: &str) -> Result<Self, toml::de::Error> {
        toml::from_str(src)
    }

    /// The index compiled into the crate.
    pub fn builtin() -> Self {
        Self::from_toml(DOCS_TOML).expect("builtin docs.toml must parse")
    }

    /// Links for one component, matched on its part text. No duplicates.
    pub fn for_component(&self, c: &ComponentDef) -> Vec<DocLink> {
        let part = c.part.to_lowercase();
        let mut out: Vec<DocLink> = Vec::new();
        for p in &self.parts {
            if p.patterns.iter().any(|m| part.contains(&m.to_lowercase())) {
                for l in &p.links {
                    if !out.iter().any(|o| o.url == l.url) {
                        out.push(l.clone());
                    }
                }
            }
        }
        out
    }

    /// Links for a whole board (service manual, schematics...).
    pub fn for_board(&self, board_id: &str) -> Vec<DocLink> {
        self.board
            .iter()
            .filter(|b| b.board == board_id)
            .map(|b| b.link.clone())
            .collect()
    }

    #[cfg(test)]
    fn all_links(&self) -> impl Iterator<Item = &DocLink> {
        self.board
            .iter()
            .map(|b| &b.link)
            .chain(self.parts.iter().flat_map(|p| p.links.iter()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builtin;

    #[test]
    fn links_are_well_formed() {
        let idx = DocIndex::builtin();
        for l in idx.all_links() {
            assert!(
                l.url.starts_with("https://") || l.url.starts_with("http://"),
                "bad url {}",
                l.url
            );
            assert!(!l.title.is_empty());
            assert!(
                [
                    "datasheet",
                    "reference",
                    "schematic",
                    "manual",
                    "measurements"
                ]
                .contains(&l.kind.as_str()),
                "unknown kind {}",
                l.kind
            );
        }
    }

    #[test]
    fn every_chip_on_250469_has_documentation() {
        // Chips (U*) must have links; discrete parts get them as they are added.
        let idx = DocIndex::builtin();
        let b = builtin::board("250469").unwrap();
        for c in b
            .components
            .iter()
            .filter(|c| c.designator.starts_with('U'))
        {
            assert!(
                !idx.for_component(c).is_empty(),
                "{} ({}) has no documentation link",
                c.designator,
                c.part
            );
        }
        assert!(idx.for_board("250469").len() >= 3);
    }
}
