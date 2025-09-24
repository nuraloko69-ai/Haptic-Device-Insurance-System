;; Tactile Failure Claims Contract
;; Payouts when haptic devices fail to provide accurate tactile feedback

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_POLICY_NOT_FOUND (err u301))
(define-constant ERR_CLAIM_NOT_FOUND (err u302))
(define-constant ERR_INVALID_CLAIM (err u303))
(define-constant ERR_INSUFFICIENT_FUNDS (err u304))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u305))
(define-constant ERR_POLICY_EXPIRED (err u306))
(define-constant ERR_CLAIM_REJECTED (err u307))

;; Claim thresholds and limits
(define-constant MIN_TACTILE_ACCURACY u75)     ;; Minimum 75% accuracy threshold
(define-constant MAX_CLAIM_AMOUNT u50000000000) ;; 50,000 STX maximum claim
(define-constant CLAIM_PROCESSING_TIME u2016)  ;; ~2 weeks in blocks
(define-constant PREMIUM_BASE_RATE u1000000)   ;; 1 STX base premium
(define-constant POLICY_DURATION_BLOCKS u144000) ;; ~1 year in blocks

;; Data Variables
(define-data-var total-policies uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-payouts uint u0)
(define-data-var insurance-pool uint u0)
(define-data-var claim-processing-fee uint u100000) ;; 0.1 STX processing fee

;; Insurance policy structure
(define-map insurance-policies
    { policy-id: (string-ascii 64) }
    {
        policyholder: principal,
        device-id: (string-ascii 64),
        device-type: (string-ascii 50),
        coverage-amount: uint,
        premium-paid: uint,
        policy-start: uint,
        policy-end: uint,
        is-active: bool,
        claim-count: uint,
        risk-score: uint
    }
)

;; Claims tracking
(define-map insurance-claims
    { claim-id: (string-ascii 64) }
    {
        policy-id: (string-ascii 64),
        claimant: principal,
        device-id: (string-ascii 64),
        claim-amount: uint,
        claim-reason: (string-ascii 200),
        tactile-accuracy: uint,
        failure-timestamp: uint,
        claim-timestamp: uint,
        status: (string-ascii 20),
        evidence-hash: (string-ascii 64),
        assessor: (optional principal),
        payout-amount: uint
    }
)

;; Claim evidence and documentation
(define-map claim-evidence
    { claim-id: (string-ascii 64) }
    {
        device-logs: (string-ascii 500),
        performance-data: (string-ascii 500),
        witness-statements: (string-ascii 500),
        repair-estimates: uint,
        replacement-cost: uint
    }
)

;; Premium calculation factors
(define-map risk-factors
    { device-type: (string-ascii 50) }
    {
        base-multiplier: uint,
        failure-rate: uint,
        average-claim-amount: uint,
        risk-category: (string-ascii 20)
    }
)

;; Claim assessment results
(define-map claim-assessments
    { claim-id: (string-ascii 64) }
    {
        assessor: principal,
        assessment-date: uint,
        failure-confirmed: bool,
        coverage-applicable: bool,
        recommended-payout: uint,
        assessment-notes: (string-ascii 300)
    }
)

;; Read-only functions

;; Get insurance policy details
(define-read-only (get-policy (policy-id (string-ascii 64)))
    (map-get? insurance-policies { policy-id: policy-id })
)

;; Get claim details
(define-read-only (get-claim (claim-id (string-ascii 64)))
    (map-get? insurance-claims { claim-id: claim-id })
)

;; Get claim evidence
(define-read-only (get-claim-evidence (claim-id (string-ascii 64)))
    (map-get? claim-evidence { claim-id: claim-id })
)

;; Get risk factors for device type
(define-read-only (get-risk-factors (device-type (string-ascii 50)))
    (map-get? risk-factors { device-type: device-type })
)

;; Get claim assessment
(define-read-only (get-claim-assessment (claim-id (string-ascii 64)))
    (map-get? claim-assessments { claim-id: claim-id })
)

;; Calculate premium for device type and coverage
(define-read-only (calculate-premium (device-type (string-ascii 50)) (coverage-amount uint))
    (match (get-risk-factors device-type)
        risk-data
        (let (
            (base-multiplier (get base-multiplier risk-data))
            (failure-rate (get failure-rate risk-data))
            (premium (/ (* (* coverage-amount base-multiplier) failure-rate) u10000))
        )
        (some (if (> premium PREMIUM_BASE_RATE) premium PREMIUM_BASE_RATE)))
        (some PREMIUM_BASE_RATE) ;; Default premium if no risk data
    )
)

;; Check if policy is active and valid
(define-read-only (is-policy-active (policy-id (string-ascii 64)))
    (match (get-policy policy-id)
        policy-data
        (and (get is-active policy-data)
             (< stacks-block-height (get policy-end policy-data)))
        false
    )
)

;; Check claim eligibility
(define-read-only (is-claim-eligible (policy-id (string-ascii 64)) (tactile-accuracy uint))
    (and (is-policy-active policy-id)
         (< tactile-accuracy MIN_TACTILE_ACCURACY))
)

;; Public functions

;; Purchase insurance policy
(define-public (purchase-policy 
    (policy-id (string-ascii 64))
    (device-id (string-ascii 64))
    (device-type (string-ascii 50))
    (coverage-amount uint)
    )
    (let (
        (current-block stacks-block-height)
        (premium (default-to PREMIUM_BASE_RATE (calculate-premium device-type coverage-amount)))
    )
    (asserts! (is-none (get-policy policy-id)) ERR_INVALID_CLAIM)
    (asserts! (<= coverage-amount MAX_CLAIM_AMOUNT) ERR_INVALID_CLAIM)
    
    ;; Transfer premium from buyer
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    ;; Create insurance policy
    (map-set insurance-policies
        { policy-id: policy-id }
        {
            policyholder: tx-sender,
            device-id: device-id,
            device-type: device-type,
            coverage-amount: coverage-amount,
            premium-paid: premium,
            policy-start: current-block,
            policy-end: (+ current-block POLICY_DURATION_BLOCKS),
            is-active: true,
            claim-count: u0,
            risk-score: u50 ;; Default medium risk
        }
    )
    
    ;; Add premium to insurance pool
    (var-set insurance-pool (+ (var-get insurance-pool) premium))
    (var-set total-policies (+ (var-get total-policies) u1))
    
    (ok policy-id)
    )
)

;; File insurance claim for tactile feedback failure
(define-public (file-claim
    (claim-id (string-ascii 64))
    (policy-id (string-ascii 64))
    (claim-amount uint)
    (claim-reason (string-ascii 200))
    (tactile-accuracy uint)
    (failure-timestamp uint)
    (evidence-hash (string-ascii 64))
    )
    (let (
        (current-block stacks-block-height)
        (policy-data (unwrap! (get-policy policy-id) ERR_POLICY_NOT_FOUND))
        (policyholder (get policyholder policy-data))
    )
    
    ;; Verify policy ownership and eligibility
    (asserts! (is-eq tx-sender policyholder) ERR_UNAUTHORIZED)
    (asserts! (is-claim-eligible policy-id tactile-accuracy) ERR_INVALID_CLAIM)
    (asserts! (is-none (get-claim claim-id)) ERR_INVALID_CLAIM)
    (asserts! (<= claim-amount (get coverage-amount policy-data)) ERR_INVALID_CLAIM)
    
    ;; Pay claim processing fee
    (try! (stx-transfer? (var-get claim-processing-fee) tx-sender (as-contract tx-sender)))
    
    ;; Create claim record
    (map-set insurance-claims
        { claim-id: claim-id }
        {
            policy-id: policy-id,
            claimant: tx-sender,
            device-id: (get device-id policy-data),
            claim-amount: claim-amount,
            claim-reason: claim-reason,
            tactile-accuracy: tactile-accuracy,
            failure-timestamp: failure-timestamp,
            claim-timestamp: current-block,
            status: "FILED",
            evidence-hash: evidence-hash,
            assessor: none,
            payout-amount: u0
        }
    )
    
    ;; Update policy claim count
    (map-set insurance-policies
        { policy-id: policy-id }
        (merge policy-data {
            claim-count: (+ (get claim-count policy-data) u1)
        })
    )
    
    (var-set total-claims (+ (var-get total-claims) u1))
    (ok claim-id)
    )
)

;; Submit claim evidence
(define-public (submit-evidence
    (claim-id (string-ascii 64))
    (device-logs (string-ascii 500))
    (performance-data (string-ascii 500))
    (witness-statements (string-ascii 500))
    (repair-estimates uint)
    (replacement-cost uint)
    )
    (let (
        (claim-data (unwrap! (get-claim claim-id) ERR_CLAIM_NOT_FOUND))
        (claimant (get claimant claim-data))
    )
    
    ;; Verify claim ownership
    (asserts! (is-eq tx-sender claimant) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status claim-data) "FILED") ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Store evidence
    (map-set claim-evidence
        { claim-id: claim-id }
        {
            device-logs: device-logs,
            performance-data: performance-data,
            witness-statements: witness-statements,
            repair-estimates: repair-estimates,
            replacement-cost: replacement-cost
        }
    )
    
    ;; Update claim status
    (map-set insurance-claims
        { claim-id: claim-id }
        (merge claim-data { status: "UNDER_REVIEW" })
    )
    
    (ok true)
    )
)

;; Assess claim (assessor only)
(define-public (assess-claim
    (claim-id (string-ascii 64))
    (failure-confirmed bool)
    (coverage-applicable bool)
    (recommended-payout uint)
    (assessment-notes (string-ascii 300))
    )
    (let (
        (current-block stacks-block-height)
        (claim-data (unwrap! (get-claim claim-id) ERR_CLAIM_NOT_FOUND))
    )
    
    ;; Only contract owner can assess claims for now
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status claim-data) "UNDER_REVIEW") ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Record assessment
    (map-set claim-assessments
        { claim-id: claim-id }
        {
            assessor: tx-sender,
            assessment-date: current-block,
            failure-confirmed: failure-confirmed,
            coverage-applicable: coverage-applicable,
            recommended-payout: recommended-payout,
            assessment-notes: assessment-notes
        }
    )
    
    ;; Update claim status and payout amount
    (let (
        (new-status (if (and failure-confirmed coverage-applicable) "APPROVED" "REJECTED"))
        (payout (if (and failure-confirmed coverage-applicable) recommended-payout u0))
    )
    
    (map-set insurance-claims
        { claim-id: claim-id }
        (merge claim-data {
            status: new-status,
            assessor: (some tx-sender),
            payout-amount: payout
        })
    )
    
    (ok { status: new-status, payout: payout })
    )
    )
)

;; Process approved claim payout
(define-public (process-payout (claim-id (string-ascii 64)))
    (let (
        (claim-data (unwrap! (get-claim claim-id) ERR_CLAIM_NOT_FOUND))
        (claimant (get claimant claim-data))
        (payout-amount (get payout-amount claim-data))
        (current-pool (var-get insurance-pool))
    )
    
    ;; Verify claim status and authorization
    (asserts! (is-eq (get status claim-data) "APPROVED") ERR_INVALID_CLAIM)
    (asserts! (> payout-amount u0) ERR_INVALID_CLAIM)
    (asserts! (>= current-pool payout-amount) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer payout to claimant
    (try! (as-contract (stx-transfer? payout-amount tx-sender claimant)))
    
    ;; Update claim status and pool
    (map-set insurance-claims
        { claim-id: claim-id }
        (merge claim-data { status: "PAID" })
    )
    
    (var-set insurance-pool (- current-pool payout-amount))
    (var-set total-payouts (+ (var-get total-payouts) payout-amount))
    
    (ok payout-amount)
    )
)

;; Administrative functions

;; Set risk factors for device types (contract owner only)
(define-public (set-risk-factors
    (device-type (string-ascii 50))
    (base-multiplier uint)
    (failure-rate uint)
    (average-claim-amount uint)
    (risk-category (string-ascii 20))
    )
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        
        (map-set risk-factors
            { device-type: device-type }
            {
                base-multiplier: base-multiplier,
                failure-rate: failure-rate,
                average-claim-amount: average-claim-amount,
                risk-category: risk-category
            }
        )
        (ok true)
    )
)

;; Add funds to insurance pool
(define-public (fund-insurance-pool (amount uint))
    (begin
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set insurance-pool (+ (var-get insurance-pool) amount))
        (ok amount)
    )
)

;; Set claim processing fee (contract owner only)
(define-public (set-processing-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set claim-processing-fee new-fee)
        (ok true)
    )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-policies: (var-get total-policies),
        total-claims: (var-get total-claims),
        total-payouts: (var-get total-payouts),
        insurance-pool: (var-get insurance-pool),
        processing-fee: (var-get claim-processing-fee)
    }
)
