-- The first four columns match the existing application event writer.
CREATE TABLE IF NOT EXISTS bike_sharing.events (
    ts DateTime64(3, 'UTC'),
    action LowCardinality(String),
    item_id UInt64,
    owner String,
    bike_id Nullable(UInt64),
    trip_id Nullable(UInt64),
    latitude Nullable(Float64),
    longitude Nullable(Float64)
)
ENGINE = MergeTree
PARTITION BY toYYYYMM(ts)
ORDER BY (ts, action, item_id)
