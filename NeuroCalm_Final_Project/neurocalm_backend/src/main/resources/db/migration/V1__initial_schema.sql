-- NeuroCalm initial MySQL schema
CREATE TABLE users (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    email VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
) ENGINE=InnoDB;

CREATE TABLE massage_sessions (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    user_id BIGINT NOT NULL,
    start_time TIMESTAMP(6) NOT NULL,
    end_time TIMESTAMP(6) NULL,
    status VARCHAR(20) NOT NULL,
    intensity VARCHAR(20) NULL,
    rhythm VARCHAR(100) NULL,
    duration_seconds BIGINT NULL,
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB;
CREATE INDEX idx_sessions_user ON massage_sessions(user_id);

CREATE TABLE ppg_readings (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    session_id BIGINT NOT NULL,
    recorded_at TIMESTAMP(6) NOT NULL,
    raw_value DOUBLE NOT NULL,
    bvp DOUBLE NULL,
    heart_rate INT NULL,
    heart_rate_estimated BOOLEAN NOT NULL DEFAULT FALSE,
    quality VARCHAR(20) NOT NULL,
    motor_active_during BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT fk_ppg_session FOREIGN KEY (session_id) REFERENCES massage_sessions(id) ON DELETE CASCADE
) ENGINE=InnoDB;
CREATE INDEX idx_ppg_session_time ON ppg_readings(session_id, recorded_at);

CREATE TABLE motor_events (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    session_id BIGINT NOT NULL,
    zone VARCHAR(20) NOT NULL,
    activity_type VARCHAR(30) NOT NULL,
    pwm_duty INT NOT NULL,
    rhythm VARCHAR(100) NULL,
    event_time TIMESTAMP(6) NOT NULL,
    CONSTRAINT fk_motor_session FOREIGN KEY (session_id) REFERENCES massage_sessions(id) ON DELETE CASCADE
) ENGINE=InnoDB;
CREATE INDEX idx_motor_session_time ON motor_events(session_id, event_time);

CREATE TABLE session_summaries (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    session_id BIGINT NOT NULL UNIQUE,
    duration_seconds BIGINT NOT NULL,
    total_readings BIGINT NOT NULL,
    good_readings BIGINT NOT NULL,
    moderate_readings BIGINT NOT NULL,
    poor_readings BIGINT NOT NULL,
    readings_during_motor_activity BIGINT NOT NULL,
    poor_readings_during_motor BIGINT NOT NULL,
    average_heart_rate DOUBLE NULL,
    peak_heart_rate INT NULL,
    note VARCHAR(500) NULL,
    created_at TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_summary_session FOREIGN KEY (session_id) REFERENCES massage_sessions(id) ON DELETE CASCADE
) ENGINE=InnoDB;
