CREATE DATABASE IF NOT EXISTS appdb;
USE appdb;

CREATE TABLE IF NOT EXISTS employees (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name        VARCHAR(120) NOT NULL,
  email       VARCHAR(190) NOT NULL UNIQUE,
  department  VARCHAR(80)  NOT NULL,
  status      ENUM('PENDING','ACTIVE','SUSPENDED','OFFBOARDED') NOT NULL DEFAULT 'PENDING',
  role        VARCHAR(40)  NOT NULL,                -- matches the Cognito group and Ansible device_role
  cognito_sub VARCHAR(64)  NULL,                    -- filled in by the onboarding workflow
  device_id   VARCHAR(64)  NULL,                    -- filled in when a working environment is provisioned
  created_at  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  INDEX idx_status (status),
  INDEX idx_role (role)
);

-- Audit trail for onboarding/offboarding steps
CREATE TABLE IF NOT EXISTS lifecycle_events (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  employee_id INT UNSIGNED NOT NULL,
  event_type  VARCHAR(40) NOT NULL,                 -- STATES
  detail      JSON NULL,
  actor       VARCHAR(190) NULL,                    -- who triggered it (HR user email or 'stepfunctions')
  created_at  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_emp (employee_id),
  CONSTRAINT fk_events_emp FOREIGN KEY (employee_id) REFERENCES employees(id)
);

-- Existing SOAR table from Case Study 2 (kept so the SOAR module keeps working)
CREATE DATABASE IF NOT EXISTS soar;
CREATE TABLE IF NOT EXISTS soar.events (
  id CHAR(36) PRIMARY KEY, ts DATETIME NOT NULL, source VARCHAR(64),
  event_type VARCHAR(128), severity FLOAT, source_ip VARCHAR(45), raw JSON
);
1