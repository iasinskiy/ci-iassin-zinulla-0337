USE campus;

CREATE TABLE IF NOT EXISTS items (
    id integer AUTO_INCREMENT PRIMARY KEY,
    title varchar(200) NOT NULL,
    description text NOT NULL,
    created_at datetime NOT NULL,
    attachment_key varchar(300),
    attachment_name varchar(200),
    attachment_type varchar(100)
);

CREATE TABLE IF NOT EXISTS bikes (
    id bigint AUTO_INCREMENT PRIMARY KEY,
    fleet_code varchar(32) NOT NULL UNIQUE,
    status varchar(16) NOT NULL CHECK (status IN ('available', 'in_use', 'maintenance'))
);

CREATE TABLE IF NOT EXISTS trips (
    id bigint AUTO_INCREMENT PRIMARY KEY,
    bike_id bigint NOT NULL REFERENCES bikes(id),
    origin_station text NOT NULL,
    destination_station text,
    started_at timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ended_at timestamp NULL,
    CHECK (ended_at >= started_at),
    CHECK ((destination_station IS NULL) = (ended_at IS NULL))
);

INSERT IGNORE INTO bikes (fleet_code, status)
VALUES ('BIKE-001', 'available'), ('BIKE-002', 'available');
