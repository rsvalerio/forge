//! rust-ci.yml fixture for private git dependencies: everything here comes from the
//! private dependency, so no gate passes unless cargo fetched it.

/// The answer, from the private dependency.
///
/// ```
/// assert_eq!(forge_fixture_private_https::answer(), 42);
/// ```
pub fn answer() -> u32 {
    forge_fixture_private::answer()
}

#[cfg(test)]
mod tests {
    use super::answer;

    #[test]
    fn answers() {
        assert_eq!(answer(), 42);
    }
}
