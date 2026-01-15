;; ForestX - Blockchain Deforestation Tracker
;; A transparent land-use verification system for monitoring forest cover changes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-parcel-not-found (err u105))
(define-constant err-invalid-coverage (err u106))
(define-constant err-reporter-not-authorized (err u107))
(define-constant err-invalid-change-type (err u108))
(define-constant err-invalid-coordinates (err u109))
(define-constant err-invalid-area (err u110))

;; Data Variables
(define-data-var parcel-id-nonce uint u0)
(define-data-var report-id-nonce uint u0)
(define-data-var total-parcels-registered uint u0)
(define-data-var total-reports-submitted uint u0)
(define-data-var contract-paused bool false)

;; Data Maps

;; Land parcel registry
(define-map land-parcels
  { parcel-id: uint }
  {
    latitude: int,
    longitude: int,
    area-hectares: uint,
    initial-forest-coverage: uint,
    current-forest-coverage: uint,
    jurisdiction: (string-ascii 100),
    registered-at: uint,
    registered-by: principal,
    last-updated: uint,
    total-reports: uint,
    status: (string-ascii 20)
  }
)

;; Change reports tracking
(define-map change-reports
  { report-id: uint }
  {
    parcel-id: uint,
    reporter: principal,
    reported-at: uint,
    previous-coverage: uint,
    new-coverage: uint,
    change-type: (string-ascii 20),
    coverage-delta: int,
    verified: bool,
    verification-count: uint,
    satellite-data-hash: (string-ascii 64),
    notes: (string-ascii 256)
  }
)

;; Authorized reporters registry
(define-map authorized-reporters
  { reporter: principal }
  {
    authorized-at: uint,
    authorized-by: principal,
    organization: (string-ascii 100),
    total-reports: uint,
    active: bool
  }
)

;; Parcel ownership tracking
(define-map parcel-ownership
  { parcel-id: uint }
  { owner: principal, assigned-at: uint }
)

;; Report validators
(define-map report-verifications
  { report-id: uint, validator: principal }
  { verified-at: uint, approved: bool }
)

;; Jurisdiction statistics
(define-map jurisdiction-stats
  { jurisdiction: (string-ascii 100) }
  {
    total-parcels: uint,
    total-area: uint,
    total-reports: uint,
    avg-forest-coverage: uint
  }
)

;; Reporter performance metrics
(define-map reporter-metrics
  { reporter: principal }
  {
    reports-submitted: uint,
    reports-verified: uint,
    last-report-at: uint
  }
)

;; Read-only functions

(define-read-only (get-parcel-info (parcel-id uint))
  (map-get? land-parcels { parcel-id: parcel-id })
)

(define-read-only (get-report-info (report-id uint))
  (map-get? change-reports { report-id: report-id })
)

(define-read-only (is-reporter-authorized (reporter principal))
  (match (map-get? authorized-reporters { reporter: reporter })
    auth-info (get active auth-info)
    false
  )
)

(define-read-only (get-reporter-info (reporter principal))
  (map-get? authorized-reporters { reporter: reporter })
)

(define-read-only (get-parcel-owner (parcel-id uint))
  (map-get? parcel-ownership { parcel-id: parcel-id })
)

(define-read-only (get-total-parcels)
  (var-get total-parcels-registered)
)

(define-read-only (get-total-reports)
  (var-get total-reports-submitted)
)

(define-read-only (get-jurisdiction-stats (jurisdiction (string-ascii 100)))
  (map-get? jurisdiction-stats { jurisdiction: jurisdiction })
)

(define-read-only (get-reporter-metrics (reporter principal))
  (map-get? reporter-metrics { reporter: reporter })
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-report-verification (report-id uint) (validator principal))
  (map-get? report-verifications { report-id: report-id, validator: validator })
)

(define-read-only (calculate-deforestation-rate (parcel-id uint))
  (match (map-get? land-parcels { parcel-id: parcel-id })
    parcel-info
      (let
        (
          (initial (get initial-forest-coverage parcel-info))
          (current (get current-forest-coverage parcel-info))
        )
        (if (> initial u0)
          (ok (/ (* (- initial current) u100) initial))
          (err err-invalid-input)
        )
      )
    (err err-parcel-not-found)
  )
)

;; Private functions

(define-private (update-jurisdiction-stats 
  (jurisdiction (string-ascii 100)) 
  (area uint) 
  (coverage uint))
  (let
    (
      (current-stats (default-to 
        { total-parcels: u0, total-area: u0, total-reports: u0, avg-forest-coverage: u0 }
        (map-get? jurisdiction-stats { jurisdiction: jurisdiction })
      ))
    )
    (map-set jurisdiction-stats
      { jurisdiction: jurisdiction }
      {
        total-parcels: (+ (get total-parcels current-stats) u1),
        total-area: (+ (get total-area current-stats) area),
        total-reports: (get total-reports current-stats),
        avg-forest-coverage: coverage
      }
    )
    true
  )
)

(define-private (increment-reporter-metrics (reporter principal) (current-block uint))
  (let
    (
      (current-metrics (default-to
        { reports-submitted: u0, reports-verified: u0, last-report-at: u0 }
        (map-get? reporter-metrics { reporter: reporter })
      ))
    )
    (map-set reporter-metrics
      { reporter: reporter }
      {
        reports-submitted: (+ (get reports-submitted current-metrics) u1),
        reports-verified: (get reports-verified current-metrics),
        last-report-at: current-block
      }
    )
    true
  )
)

;; Public functions

(define-public (register-land-parcel
  (latitude int)
  (longitude int)
  (area-hectares uint)
  (initial-coverage uint)
  (jurisdiction (string-ascii 100)))
  (let
    (
      (new-parcel-id (+ (var-get parcel-id-nonce) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (and (>= latitude (* -90 1000000)) (<= latitude (* 90 1000000))) err-invalid-coordinates)
    (asserts! (and (>= longitude (* -180 1000000)) (<= longitude (* 180 1000000))) err-invalid-coordinates)
    (asserts! (> area-hectares u0) err-invalid-area)
    (asserts! (<= initial-coverage u100) err-invalid-coverage)
    
    (map-set land-parcels
      { parcel-id: new-parcel-id }
      {
        latitude: latitude,
        longitude: longitude,
        area-hectares: area-hectares,
        initial-forest-coverage: initial-coverage,
        current-forest-coverage: initial-coverage,
        jurisdiction: jurisdiction,
        registered-at: current-block,
        registered-by: tx-sender,
        last-updated: current-block,
        total-reports: u0,
        status: "active"
      }
    )
    
    (map-set parcel-ownership
      { parcel-id: new-parcel-id }
      { owner: tx-sender, assigned-at: current-block }
    )
    
    (update-jurisdiction-stats jurisdiction area-hectares initial-coverage)
    (var-set parcel-id-nonce new-parcel-id)
    (var-set total-parcels-registered (+ (var-get total-parcels-registered) u1))
    (ok new-parcel-id)
  )
)

(define-public (authorize-reporter 
  (reporter principal) 
  (organization (string-ascii 100)))
  (let
    (
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-reporters { reporter: reporter })) err-already-exists)
    
    (map-set authorized-reporters
      { reporter: reporter }
      {
        authorized-at: current-block,
        authorized-by: tx-sender,
        organization: organization,
        total-reports: u0,
        active: true
      }
    )
    (ok true)
  )
)

(define-public (revoke-reporter (reporter principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? authorized-reporters { reporter: reporter })
      auth-info
        (begin
          (map-set authorized-reporters
            { reporter: reporter }
            (merge auth-info { active: false })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

(define-public (submit-change-report
  (parcel-id uint)
  (new-coverage uint)
  (change-type (string-ascii 20))
  (satellite-hash (string-ascii 64))
  (notes (string-ascii 256)))
  (let
    (
      (new-report-id (+ (var-get report-id-nonce) u1))
      (parcel-info (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-parcel-not-found))
      (previous-coverage (get current-forest-coverage parcel-info))
      (delta (- (to-int new-coverage) (to-int previous-coverage)))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (is-reporter-authorized tx-sender) err-reporter-not-authorized)
    (asserts! (<= new-coverage u100) err-invalid-coverage)
    
    (map-set change-reports
      { report-id: new-report-id }
      {
        parcel-id: parcel-id,
        reporter: tx-sender,
        reported-at: current-block,
        previous-coverage: previous-coverage,
        new-coverage: new-coverage,
        change-type: change-type,
        coverage-delta: delta,
        verified: false,
        verification-count: u0,
        satellite-data-hash: satellite-hash,
        notes: notes
      }
    )
    
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-info 
        {
          current-forest-coverage: new-coverage,
          last-updated: current-block,
          total-reports: (+ (get total-reports parcel-info) u1)
        }
      )
    )
    
    (increment-reporter-metrics tx-sender current-block)
    (var-set report-id-nonce new-report-id)
    (var-set total-reports-submitted (+ (var-get total-reports-submitted) u1))
    (ok new-report-id)
  )
)

(define-public (verify-report (report-id uint) (approved bool))
  (let
    (
      (report-info (unwrap! (map-get? change-reports { report-id: report-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-reporter-authorized tx-sender) err-reporter-not-authorized)
    (asserts! (is-none (map-get? report-verifications 
      { report-id: report-id, validator: tx-sender })) err-already-exists)
    
    (map-set report-verifications
      { report-id: report-id, validator: tx-sender }
      { verified-at: current-block, approved: approved }
    )
    
    (map-set change-reports
      { report-id: report-id }
      (merge report-info 
        {
          verification-count: (+ (get verification-count report-info) u1),
          verified: (if (>= (+ (get verification-count report-info) u1) u2) true false)
        }
      )
    )
    (ok true)
  )
)

(define-public (update-parcel-status (parcel-id uint) (new-status (string-ascii 20)))
  (let
    (
      (parcel-info (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-parcel-not-found))
      (ownership (unwrap! (map-get? parcel-ownership { parcel-id: parcel-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (or 
      (is-eq tx-sender (get owner ownership))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-info { status: new-status, last-updated: current-block })
    )
    (ok true)
  )
)

(define-public (transfer-parcel-ownership (parcel-id uint) (new-owner principal))
  (let
    (
      (ownership (unwrap! (map-get? parcel-ownership { parcel-id: parcel-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender (get owner ownership)) err-unauthorized)
    
    (map-set parcel-ownership
      { parcel-id: parcel-id }
      { owner: new-owner, assigned-at: current-block }
    )
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

(define-public (batch-register-parcels
  (parcels (list 10 {
    latitude: int,
    longitude: int,
    area: uint,
    coverage: uint,
    jurisdiction: (string-ascii 100)
  })))
  (ok (map register-parcel-from-tuple parcels))
)

(define-private (register-parcel-from-tuple (parcel-data {
  latitude: int,
  longitude: int,
  area: uint,
  coverage: uint,
  jurisdiction: (string-ascii 100)
}))
  (register-land-parcel
    (get latitude parcel-data)
    (get longitude parcel-data)
    (get area parcel-data)
    (get coverage parcel-data)
    (get jurisdiction parcel-data)
  )
)


