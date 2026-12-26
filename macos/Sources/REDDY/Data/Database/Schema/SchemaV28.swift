/// Indexes for two lookups made while something starts to play, both of which scanned a whole table on the main thread: other copies of a film
/// (`movies.normalized_title`) and the other variants of a channel (`stream_variants.variant_id`).
enum SchemaV28 {
    static let sql = """
    CREATE INDEX IF NOT EXISTS idx_movies_normtitle ON movies(normalized_title);
    CREATE INDEX IF NOT EXISTS idx_variants_variant ON stream_variants(variant_id);
    """
}
