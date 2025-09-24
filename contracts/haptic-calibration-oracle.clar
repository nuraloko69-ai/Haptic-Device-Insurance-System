;; Haptic Calibration Oracle Contract
;; Monitor haptic device calibration and tactile feedback accuracy

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_DEVICE_NOT_FOUND (err u101))
(define-constant ERR_INVALID_CALIBRATION (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))

;; Calibration tolerance thresholds (in micrometers)
(define-constant POSITION_TOLERANCE u100) ;; 0.1mm
(define-constant ROTATION_TOLERANCE u50)  ;; 0.05 degrees
(define-constant RESPONSE_TIME_MAX u10000) ;; 10ms in microseconds

;; Data Variables
(define-data-var total-devices uint u0)
(define-data-var calibration-fee uint u1000000) ;; 1 STX in microSTX

;; Device calibration data structure
(define-map device-calibrations
    { device-id: (string-ascii 64) }
    {
        owner: principal,
        position-x: int,
        position-y: int, 
        position-z: int,
        rotation-x: int,
        rotation-y: int,
        rotation-z: int,
        baseline-timestamp: uint,
        last-check-timestamp: uint,
        calibration-status: (string-ascii 20),
        drift-count: uint,
        accuracy-score: uint
    }
)

;; Device registration tracking
(define-map registered-devices
    { device-id: (string-ascii 64) }
    {
        owner: principal,
        device-type: (string-ascii 50),
        registration-timestamp: uint,
        is-active: bool
    }
)

;; Calibration history
(define-map calibration-history
    { device-id: (string-ascii 64), timestamp: uint }
    {
        position-drift-x: int,
        position-drift-y: int,
        position-drift-z: int,
        rotation-drift-x: int,
        rotation-drift-y: int,
        rotation-drift-z: int,
        response-time: uint,
        accuracy-percentage: uint
    }
)

;; Read-only functions

;; Get device calibration data
(define-read-only (get-device-calibration (device-id (string-ascii 64)))
    (map-get? device-calibrations { device-id: device-id })
)

;; Get device registration info
(define-read-only (get-device-registration (device-id (string-ascii 64)))
    (map-get? registered-devices { device-id: device-id })
)

;; Check if device is calibrated within tolerance
(define-read-only (is-device-calibrated (device-id (string-ascii 64)))
    (match (get-device-calibration device-id)
        calibration-data
        (let (
            (status (get calibration-status calibration-data))
        )
        (is-eq status "CALIBRATED"))
        false
    )
)

;; Get calibration accuracy score
(define-read-only (get-accuracy-score (device-id (string-ascii 64)))
    (match (get-device-calibration device-id)
        calibration-data
        (some (get accuracy-score calibration-data))
        none
    )
)

;; Get calibration history entry
(define-read-only (get-calibration-history (device-id (string-ascii 64)) (timestamp uint))
    (map-get? calibration-history { device-id: device-id, timestamp: timestamp })
)

;; Calculate position drift magnitude
(define-read-only (calculate-position-drift (device-id (string-ascii 64)))
    (match (get-device-calibration device-id)
        calibration-data
        (let (
            (drift-x (get position-x calibration-data))
            (drift-y (get position-y calibration-data))
            (drift-z (get position-z calibration-data))
            (total-drift (+ (+ (* drift-x drift-x) (* drift-y drift-y)) (* drift-z drift-z)))
        )
        (some (sqrti total-drift)))
        none
    )
)

;; Public functions

;; Register a new haptic device
(define-public (register-device (device-id (string-ascii 64)) (device-type (string-ascii 50)))
    (let (
        (current-timestamp (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_CALIBRATION))
    )
    (asserts! (is-none (get-device-registration device-id)) ERR_ALREADY_EXISTS)
    
    ;; Store device registration
    (map-set registered-devices
        { device-id: device-id }
        {
            owner: tx-sender,
            device-type: device-type,
            registration-timestamp: current-timestamp,
            is-active: true
        }
    )
    
    ;; Initialize calibration data
    (map-set device-calibrations
        { device-id: device-id }
        {
            owner: tx-sender,
            position-x: 0,
            position-y: 0,
            position-z: 0,
            rotation-x: 0,
            rotation-y: 0,
            rotation-z: 0,
            baseline-timestamp: current-timestamp,
            last-check-timestamp: current-timestamp,
            calibration-status: "UNCALIBRATED",
            drift-count: u0,
            accuracy-score: u100
        }
    )
    
    ;; Update device count
    (var-set total-devices (+ (var-get total-devices) u1))
    (ok true)
    )
)

;; Perform calibration check and update device status
(define-public (calibrate-device 
    (device-id (string-ascii 64))
    (pos-x int) (pos-y int) (pos-z int)
    (rot-x int) (rot-y int) (rot-z int)
    (response-time uint)
    )
    (let (
        (current-timestamp (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_CALIBRATION))
        (calibration-data (unwrap! (get-device-calibration device-id) ERR_DEVICE_NOT_FOUND))
        (device-owner (get owner calibration-data))
    )
    
    ;; Verify device ownership or contract owner
    (asserts! (or (is-eq tx-sender device-owner) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Calculate position and rotation drifts
    (let (
        (drift-x (- pos-x (get position-x calibration-data)))
        (drift-y (- pos-y (get position-y calibration-data)))
        (drift-z (- pos-z (get position-z calibration-data)))
        (rot-drift-x (- rot-x (get rotation-x calibration-data)))
        (rot-drift-y (- rot-y (get rotation-y calibration-data)))
        (rot-drift-z (- rot-z (get rotation-z calibration-data)))
        (position-drift-mag (sqrti (+ (+ (* drift-x drift-x) (* drift-y drift-y)) (* drift-z drift-z))))
        (rotation-drift-mag (sqrti (+ (+ (* rot-drift-x rot-drift-x) (* rot-drift-y rot-drift-y)) (* rot-drift-z rot-drift-z))))
        
        ;; Determine calibration status
        (is-position-ok (<= position-drift-mag (to-int POSITION_TOLERANCE)))
        (is-rotation-ok (<= rotation-drift-mag (to-int ROTATION_TOLERANCE)))
        (is-response-ok (<= response-time RESPONSE_TIME_MAX))
        (new-status (if (and (and is-position-ok is-rotation-ok) is-response-ok) "CALIBRATED" "OUT_OF_TOLERANCE"))
        
        ;; Calculate accuracy score (0-100)
        (position-accuracy (if is-position-ok u100 (- u100 (/ (* (to-uint position-drift-mag) u100) POSITION_TOLERANCE))))
        (rotation-accuracy (if is-rotation-ok u100 (- u100 (/ (* (to-uint rotation-drift-mag) u100) ROTATION_TOLERANCE))))
        (response-accuracy (if is-response-ok u100 (- u100 (/ (* response-time u100) RESPONSE_TIME_MAX))))
        (overall-accuracy (/ (+ (+ position-accuracy rotation-accuracy) response-accuracy) u3))
    )
    
    ;; Store calibration history
    (map-set calibration-history
        { device-id: device-id, timestamp: current-timestamp }
        {
            position-drift-x: drift-x,
            position-drift-y: drift-y,
            position-drift-z: drift-z,
            rotation-drift-x: rot-drift-x,
            rotation-drift-y: rot-drift-y,
            rotation-drift-z: rot-drift-z,
            response-time: response-time,
            accuracy-percentage: overall-accuracy
        }
    )
    
    ;; Update device calibration data
    (map-set device-calibrations
        { device-id: device-id }
        {
            owner: device-owner,
            position-x: pos-x,
            position-y: pos-y,
            position-z: pos-z,
            rotation-x: rot-x,
            rotation-y: rot-y,
            rotation-z: rot-z,
            baseline-timestamp: (get baseline-timestamp calibration-data),
            last-check-timestamp: current-timestamp,
            calibration-status: new-status,
            drift-count: (if (is-eq new-status "OUT_OF_TOLERANCE") 
                            (+ (get drift-count calibration-data) u1)
                            (get drift-count calibration-data)),
            accuracy-score: overall-accuracy
        }
    )
    
    (ok { status: new-status, accuracy: overall-accuracy })
    ))
)

;; Reset device calibration baseline
(define-public (reset-calibration-baseline (device-id (string-ascii 64)))
    (let (
        (current-timestamp (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_CALIBRATION))
        (calibration-data (unwrap! (get-device-calibration device-id) ERR_DEVICE_NOT_FOUND))
        (device-owner (get owner calibration-data))
    )
    
    ;; Verify ownership
    (asserts! (or (is-eq tx-sender device-owner) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Reset calibration to current position as new baseline
    (map-set device-calibrations
        { device-id: device-id }
        (merge calibration-data {
            baseline-timestamp: current-timestamp,
            last-check-timestamp: current-timestamp,
            calibration-status: "CALIBRATED",
            drift-count: u0,
            accuracy-score: u100
        })
    )
    (ok true)
    )
)

;; Administrative functions

;; Set calibration fee (contract owner only)
(define-public (set-calibration-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set calibration-fee new-fee)
        (ok true)
    )
)

;; Deactivate device (contract owner only)
(define-public (deactivate-device (device-id (string-ascii 64)))
    (let (
        (registration-data (unwrap! (get-device-registration device-id) ERR_DEVICE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set registered-devices
        { device-id: device-id }
        (merge registration-data { is-active: false })
    )
    (ok true)
    )
)
