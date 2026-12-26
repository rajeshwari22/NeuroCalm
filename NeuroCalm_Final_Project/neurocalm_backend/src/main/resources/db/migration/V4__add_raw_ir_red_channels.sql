
-- Add separate columns for raw MAX30100 sensor channels.
-- Existing PPG records are preserved.
-- NULL is used for historical readings where IR/RED are unavailable.

ALTER TABLE ppg_readings
    ADD COLUMN ir DOUBLE NULL,
    ADD COLUMN red DOUBLE NULL;
