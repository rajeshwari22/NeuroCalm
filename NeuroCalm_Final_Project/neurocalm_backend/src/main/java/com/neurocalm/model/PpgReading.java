
package com.neurocalm.model;

import com.neurocalm.enums.SignalQuality;
import jakarta.persistence.*;
import java.time.Instant;

/**
 * One PPG sample received from the sensor.
 *
 * MEASURED:
 * - ir: raw infrared channel from MAX30100.
 * - red: raw red-light channel from MAX30100.
 * - rawValue: legacy raw PPG value.
 * - bvp: optional processed BVP value.
 * - recordedAt: sample timestamp.
 *
 * DERIVED by the backend:
 * - quality
 * - motorActiveDuring
 * - heartRate (when estimated or supplied).
 *
 * IR and RED are stored independently.
 * Raw RED values must not be interpreted as BVP.
 */
@Entity
@Table(name = "ppg_readings")
public class PpgReading {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @ManyToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "session_id")
    private Session session;

    @Column(name = "recorded_at", nullable = false)
    private Instant recordedAt;

    @Column(name = "raw_value", nullable = false)
    private double rawValue;

    @Column(name = "ir")
    private Double ir;

    @Column(name = "red")
    private Double red;

    private Double bvp;

    @Column(name = "heart_rate")
    private Integer heartRate;

    @Column(name = "heart_rate_estimated", nullable = false)
    private boolean heartRateEstimated;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private SignalQuality quality = SignalQuality.POOR;

    @Column(name = "motor_active_during", nullable = false)
    private boolean motorActiveDuring;

    public Long getId() {
        return id;
    }

    public Session getSession() {
        return session;
    }

    public void setSession(Session session) {
        this.session = session;
    }

    public Instant getRecordedAt() {
        return recordedAt;
    }

    public void setRecordedAt(Instant recordedAt) {
        this.recordedAt = recordedAt;
    }

    public double getRawValue() {
        return rawValue;
    }

    public void setRawValue(double rawValue) {
        this.rawValue = rawValue;
    }

    public Double getIr() {
        return ir;
    }

    public void setIr(Double ir) {
        this.ir = ir;
    }

    public Double getRed() {
        return red;
    }

    public void setRed(Double red) {
        this.red = red;
    }

    public Double getBvp() {
        return bvp;
    }

    public void setBvp(Double bvp) {
        this.bvp = bvp;
    }

    public Integer getHeartRate() {
        return heartRate;
    }

    public void setHeartRate(Integer heartRate) {
        this.heartRate = heartRate;
    }

    public boolean isHeartRateEstimated() {
        return heartRateEstimated;
    }

    public void setHeartRateEstimated(boolean heartRateEstimated) {
        this.heartRateEstimated = heartRateEstimated;
    }

    public SignalQuality getQuality() {
        return quality;
    }

    public void setQuality(SignalQuality quality) {
        this.quality = quality;
    }

    public boolean isMotorActiveDuring() {
        return motorActiveDuring;
    }

    public void setMotorActiveDuring(boolean motorActiveDuring) {
        this.motorActiveDuring = motorActiveDuring;
    }
}
