;; Force Feedback Tracker Contract
;; Track force feedback consistency and device wear indicators

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_DEVICE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_MEASUREMENT (err u202))
(define-constant ERR_ALREADY_EXISTS (err u203))
(define-constant ERR_DEVICE_INACTIVE (err u204))

;; Force feedback thresholds
(define-constant MAX_FORCE_VARIANCE_PERCENT u5)  ;; 5% variance threshold
(define-constant MAX_RESPONSE_TIME_MS u10)       ;; 10ms maximum response time
(define-constant MIN_FORCE_OUTPUT u50)           ;; Minimum force output (in force units)
(define-constant MAX_FORCE_OUTPUT u10000)        ;; Maximum force output (in force units)
(define-constant WEAR_THRESHOLD_CYCLES u100000)  ;; Wear threshold in cycles

;; Data Variables
(define-data-var total-tracked-devices uint u0)
(define-data-var monitoring-fee uint u500000) ;; 0.5 STX in microSTX

;; Device force feedback tracking
(define-map force-tracking
    { device-id: (string-ascii 64) }
    {
        owner: principal,
        device-type: (string-ascii 50),
        baseline-force: uint,
        current-force: uint,
        force-variance: uint,
        response-time-ms: uint,
        total-cycles: uint,
        wear-level: uint,
        last-measurement: uint,
        status: (string-ascii 20),
        consistency-score: uint,
        is-active: bool
    }
)

;; Force measurement history
(define-map force-measurements
    { device-id: (string-ascii 64), timestamp: uint }
    {
        force-output: uint,
        response-time: uint,
        target-force: uint,
        variance-percentage: uint,
        actuator-temperature: uint,
        power-consumption: uint
    }
)

;; Wear indicator tracking
(define-map wear-indicators
    { device-id: (string-ascii 64) }
    {
        actuator-cycles: uint,
        motor-runtime-hours: uint,
        bearing-wear-factor: uint,
        lubrication-level: uint,
        vibration-amplitude: uint,
        temperature-cycles: uint,
        estimated-lifespan: uint
    }
)

;; Device alerts and notifications
(define-map device-alerts
    { device-id: (string-ascii 64), alert-type: (string-ascii 30) }
    {
        timestamp: uint,
        severity: (string-ascii 10),
        message: (string-ascii 200),
        acknowledged: bool
    }
)

;; Read-only functions

;; Get device force tracking data
(define-read-only (get-force-tracking (device-id (string-ascii 64)))
    (map-get? force-tracking { device-id: device-id })
)

;; Get force measurement history
(define-read-only (get-force-measurement (device-id (string-ascii 64)) (timestamp uint))
    (map-get? force-measurements { device-id: device-id, timestamp: timestamp })
)

;; Get wear indicators
(define-read-only (get-wear-indicators (device-id (string-ascii 64)))
    (map-get? wear-indicators { device-id: device-id })
)

;; Get device alerts
(define-read-only (get-device-alert (device-id (string-ascii 64)) (alert-type (string-ascii 30)))
    (map-get? device-alerts { device-id: device-id, alert-type: alert-type })
)

;; Calculate force consistency score
(define-read-only (calculate-consistency-score (device-id (string-ascii 64)))
    (match (get-force-tracking device-id)
        tracking-data
        (let (
            (variance (get force-variance tracking-data))
            (response-time (get response-time-ms tracking-data))
            (wear-level (get wear-level tracking-data))
            
            ;; Calculate individual scores
            (variance-score (if (<= variance MAX_FORCE_VARIANCE_PERCENT) u100 (- u100 (* variance u10))))
            (response-score (if (<= response-time MAX_RESPONSE_TIME_MS) u100 (- u100 (* response-time u5))))
            (wear-score (if (<= wear-level u50) u100 (- u100 wear-level)))
            
            ;; Calculate overall consistency score
            (overall-score (/ (+ (+ variance-score response-score) wear-score) u3))
        )
        (some overall-score))
        none
    )
)

;; Check if device needs maintenance
(define-read-only (needs-maintenance (device-id (string-ascii 64)))
    (match (get-force-tracking device-id)
        tracking-data
        (let (
            (variance (get force-variance tracking-data))
            (response-time (get response-time-ms tracking-data))
            (wear-level (get wear-level tracking-data))
            (total-cycles (get total-cycles tracking-data))
        )
        (or (or (> variance MAX_FORCE_VARIANCE_PERCENT) (> response-time MAX_RESPONSE_TIME_MS))
            (or (> wear-level u75) (> total-cycles WEAR_THRESHOLD_CYCLES))))
        false
    )
)

;; Public functions

;; Register device for force feedback tracking
(define-public (register-force-device (device-id (string-ascii 64)) (device-type (string-ascii 50)) (baseline-force uint))
    (let (
        (current-timestamp (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_MEASUREMENT))
    )
    (asserts! (is-none (get-force-tracking device-id)) ERR_ALREADY_EXISTS)
    (asserts! (and (>= baseline-force MIN_FORCE_OUTPUT) (<= baseline-force MAX_FORCE_OUTPUT)) ERR_INVALID_MEASUREMENT)
    
    ;; Initialize force tracking
    (map-set force-tracking
        { device-id: device-id }
        {
            owner: tx-sender,
            device-type: device-type,
            baseline-force: baseline-force,
            current-force: baseline-force,
            force-variance: u0,
            response-time-ms: u0,
            total-cycles: u0,
            wear-level: u0,
            last-measurement: current-timestamp,
            status: "OPERATIONAL",
            consistency-score: u100,
            is-active: true
        }
    )
    
    ;; Initialize wear indicators
    (map-set wear-indicators
        { device-id: device-id }
        {
            actuator-cycles: u0,
            motor-runtime-hours: u0,
            bearing-wear-factor: u0,
            lubrication-level: u100,
            vibration-amplitude: u0,
            temperature-cycles: u0,
            estimated-lifespan: u100
        }
    )
    
    ;; Update total device count
    (var-set total-tracked-devices (+ (var-get total-tracked-devices) u1))
    (ok true)
    )
)

;; Record force measurement and update tracking
(define-public (record-force-measurement
    (device-id (string-ascii 64))
    (force-output uint)
    (target-force uint)
    (response-time uint)
    (actuator-temp uint)
    (power-consumption uint)
    )
    (let (
        (current-timestamp (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_MEASUREMENT))
        (tracking-data (unwrap! (get-force-tracking device-id) ERR_DEVICE_NOT_FOUND))
        (device-owner (get owner tracking-data))
    )
    
    ;; Verify device ownership or contract owner
    (asserts! (or (is-eq tx-sender device-owner) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    (asserts! (get is-active tracking-data) ERR_DEVICE_INACTIVE)
    
    ;; Calculate force variance
    (let (
        (variance (if (> target-force u0)
                     (/ (* (if (>= force-output target-force)
                              (- force-output target-force)
                              (- target-force force-output)) u100) target-force)
                     u0))
        (baseline-force (get baseline-force tracking-data))
        (total-cycles (+ (get total-cycles tracking-data) u1))
        
        ;; Calculate wear level based on cycles and performance degradation
        (cycle-wear (/ (* total-cycles u100) WEAR_THRESHOLD_CYCLES))
        (performance-wear (if (> variance MAX_FORCE_VARIANCE_PERCENT) u10 u0))
        (new-wear-level (if (< (+ cycle-wear performance-wear) u100) (+ cycle-wear performance-wear) u100))
        
        ;; Determine device status
        (new-status (if (or (> variance MAX_FORCE_VARIANCE_PERCENT) (> response-time MAX_RESPONSE_TIME_MS))
                       "DEGRADED"
                       (if (> new-wear-level u75) "HIGH_WEAR" "OPERATIONAL")))
    )
    
    ;; Store measurement history
    (map-set force-measurements
        { device-id: device-id, timestamp: current-timestamp }
        {
            force-output: force-output,
            response-time: response-time,
            target-force: target-force,
            variance-percentage: variance,
            actuator-temperature: actuator-temp,
            power-consumption: power-consumption
        }
    )
    
    ;; Update force tracking data
    (map-set force-tracking
        { device-id: device-id }
        (merge tracking-data {
            current-force: force-output,
            force-variance: variance,
            response-time-ms: response-time,
            total-cycles: total-cycles,
            wear-level: new-wear-level,
            last-measurement: current-timestamp,
            status: new-status,
            consistency-score: (default-to u50 (calculate-consistency-score device-id))
        })
    )
    
    ;; Update wear indicators
    (match (get-wear-indicators device-id)
        wear-data
        (map-set wear-indicators
            { device-id: device-id }
            (merge wear-data {
                actuator-cycles: total-cycles,
                temperature-cycles: (if (> actuator-temp u80) (+ (get temperature-cycles wear-data) u1) (get temperature-cycles wear-data)),
                vibration-amplitude: (if (> variance u10) (+ (get vibration-amplitude wear-data) u1) (get vibration-amplitude wear-data)),
                estimated-lifespan: (- u100 new-wear-level)
            })
        ) true
    )
    
    ;; Generate alerts if needed
    (if (> variance MAX_FORCE_VARIANCE_PERCENT)
        (map-set device-alerts
            { device-id: device-id, alert-type: "FORCE_VARIANCE" }
            {
                timestamp: current-timestamp,
                severity: "HIGH",
                message: "Force output variance exceeds acceptable threshold",
                acknowledged: false
            }
        ) true
    )
    
    (if (> response-time MAX_RESPONSE_TIME_MS)
        (map-set device-alerts
            { device-id: device-id, alert-type: "RESPONSE_TIME" }
            {
                timestamp: current-timestamp,
                severity: "MEDIUM",
                message: "Response time exceeds acceptable threshold",
                acknowledged: false
            }
        ) true
    )
    
    (ok { variance: variance, status: new-status, wear-level: new-wear-level })
    ))
)

;; Update wear indicators manually
(define-public (update-wear-indicators
    (device-id (string-ascii 64))
    (runtime-hours uint)
    (bearing-wear uint)
    (lubrication-level uint)
    )
    (let (
        (tracking-data (unwrap! (get-force-tracking device-id) ERR_DEVICE_NOT_FOUND))
        (device-owner (get owner tracking-data))
    )
    
    ;; Verify ownership
    (asserts! (or (is-eq tx-sender device-owner) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Update wear indicators
    (match (get-wear-indicators device-id)
        wear-data
        (map-set wear-indicators
            { device-id: device-id }
            (merge wear-data {
                motor-runtime-hours: runtime-hours,
                bearing-wear-factor: bearing-wear,
                lubrication-level: lubrication-level,
                estimated-lifespan: (- u100 (/ (+ bearing-wear (- u100 lubrication-level)) u2))
            })
        ) true
    )
    
    (ok true)
    )
)

;; Acknowledge device alert
(define-public (acknowledge-alert (device-id (string-ascii 64)) (alert-type (string-ascii 30)))
    (let (
        (tracking-data (unwrap! (get-force-tracking device-id) ERR_DEVICE_NOT_FOUND))
        (device-owner (get owner tracking-data))
        (alert-data (unwrap! (get-device-alert device-id alert-type) ERR_DEVICE_NOT_FOUND))
    )
    
    ;; Verify ownership
    (asserts! (or (is-eq tx-sender device-owner) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Update alert acknowledgment
    (map-set device-alerts
        { device-id: device-id, alert-type: alert-type }
        (merge alert-data { acknowledged: true })
    )
    
    (ok true)
    )
)

;; Administrative functions

;; Set monitoring fee (contract owner only)
(define-public (set-monitoring-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set monitoring-fee new-fee)
        (ok true)
    )
)

;; Deactivate device tracking (contract owner only)
(define-public (deactivate-device-tracking (device-id (string-ascii 64)))
    (let (
        (tracking-data (unwrap! (get-force-tracking device-id) ERR_DEVICE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set force-tracking
        { device-id: device-id }
        (merge tracking-data { is-active: false })
    )
    (ok true)
    )
)
