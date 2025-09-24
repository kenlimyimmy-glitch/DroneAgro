;; DroneAgro - Drone Registry Smart Contract
;; Manages agricultural drone registration, specifications, and availability

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-UNAUTHORIZED (err u103))
(define-constant ERR-INVALID-PARAMS (err u104))
(define-constant ERR-DRONE-NOT-AVAILABLE (err u105))
(define-constant ERR-INSUFFICIENT-RATING (err u106))

;; Data Variables
(define-data-var next-drone-id uint u1)
(define-data-var contract-active bool true)
(define-data-var min-owner-rating uint u3)

;; Data Maps
(define-map drones
  { drone-id: uint }
  {
    owner: principal,
    name: (string-ascii 64),
    drone-type: (string-ascii 32),
    max-payload: uint,
    flight-time: uint,
    range: uint,
    daily-rate: uint,
    hourly-rate: uint,
    location: (string-ascii 100),
    available: bool,
    maintenance-due: uint,
    total-flights: uint,
    total-hours: uint,
    rating: uint,
    rating-count: uint,
    created-at: uint,
    updated-at: uint
  }
)

(define-map drone-capabilities
  { drone-id: uint }
  {
    spraying: bool,
    seeding: bool,
    monitoring: bool,
    mapping: bool,
    surveillance: bool,
    crop-analysis: bool,
    soil-analysis: bool,
    livestock-tracking: bool
  }
)

(define-map owner-profiles
  { owner: principal }
  {
    total-drones: uint,
    active-leases: uint,
    completed-leases: uint,
    rating: uint,
    rating-count: uint,
    joined-at: uint,
    verified: bool
  }
)

(define-map drone-maintenance
  { drone-id: uint }
  {
    last-service: uint,
    next-service: uint,
    maintenance-hours: uint,
    service-provider: (optional principal),
    maintenance-cost: uint,
    parts-replaced: (list 10 (string-ascii 50))
  }
)

;; Read-only functions
(define-read-only (get-drone (drone-id uint))
  (map-get? drones { drone-id: drone-id })
)

(define-read-only (get-drone-capabilities (drone-id uint))
  (map-get? drone-capabilities { drone-id: drone-id })
)

(define-read-only (get-owner-profile (owner principal))
  (map-get? owner-profiles { owner: owner })
)

(define-read-only (get-drone-maintenance (drone-id uint))
  (map-get? drone-maintenance { drone-id: drone-id })
)

(define-read-only (get-next-drone-id)
  (var-get next-drone-id)
)

(define-read-only (is-contract-active)
  (var-get contract-active)
)

(define-read-only (get-min-owner-rating)
  (var-get min-owner-rating)
)

(define-read-only (is-drone-available (drone-id uint))
  (match (get-drone drone-id)
    drone-data (get available drone-data)
    false
  )
)

(define-read-only (get-owner-drones (owner principal))
  (match (get-owner-profile owner)
    profile (get total-drones profile)
    u0
  )
)

;; Public functions
(define-public (register-drone 
  (name (string-ascii 64))
  (drone-type (string-ascii 32))
  (max-payload uint)
  (flight-time uint)
  (range uint)
  (daily-rate uint)
  (hourly-rate uint)
  (location (string-ascii 100))
  (spraying bool)
  (seeding bool)
  (monitoring bool)
  (mapping bool)
  (surveillance bool)
  (crop-analysis bool)
  (soil-analysis bool)
  (livestock-tracking bool)
)
  (let 
    (
      (drone-id (var-get next-drone-id))
      (current-block stacks-block-height)
    )
    (asserts! (var-get contract-active) (err u999))
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (> max-payload u0) ERR-INVALID-PARAMS)
    (asserts! (> flight-time u0) ERR-INVALID-PARAMS)
    (asserts! (> range u0) ERR-INVALID-PARAMS)
    (asserts! (> daily-rate u0) ERR-INVALID-PARAMS)
    (asserts! (> hourly-rate u0) ERR-INVALID-PARAMS)
    
    ;; Register drone
    (map-set drones
      { drone-id: drone-id }
      {
        owner: tx-sender,
        name: name,
        drone-type: drone-type,
        max-payload: max-payload,
        flight-time: flight-time,
        range: range,
        daily-rate: daily-rate,
        hourly-rate: hourly-rate,
        location: location,
        available: true,
        maintenance-due: (+ current-block u4320), ;; ~30 days
        total-flights: u0,
        total-hours: u0,
        rating: u5,
        rating-count: u0,
        created-at: current-block,
        updated-at: current-block
      }
    )
    
    ;; Set drone capabilities
    (map-set drone-capabilities
      { drone-id: drone-id }
      {
        spraying: spraying,
        seeding: seeding,
        monitoring: monitoring,
        mapping: mapping,
        surveillance: surveillance,
        crop-analysis: crop-analysis,
        soil-analysis: soil-analysis,
        livestock-tracking: livestock-tracking
      }
    )
    
    ;; Initialize maintenance record
    (map-set drone-maintenance
      { drone-id: drone-id }
      {
        last-service: current-block,
        next-service: (+ current-block u4320),
        maintenance-hours: u0,
        service-provider: none,
        maintenance-cost: u0,
        parts-replaced: (list)
      }
    )
    
    ;; Update owner profile
    (update-owner-profile tx-sender)
    
    ;; Increment drone ID counter
    (var-set next-drone-id (+ drone-id u1))
    
    (ok drone-id)
  )
)

(define-public (update-drone-availability (drone-id uint) (available bool))
  (let
    (
      (drone-data (unwrap! (get-drone drone-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner drone-data) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (var-get contract-active) (err u999))
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone-data { 
        available: available,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (update-drone-rates (drone-id uint) (daily-rate uint) (hourly-rate uint))
  (let
    (
      (drone-data (unwrap! (get-drone drone-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner drone-data) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> daily-rate u0) ERR-INVALID-PARAMS)
    (asserts! (> hourly-rate u0) ERR-INVALID-PARAMS)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone-data { 
        daily-rate: daily-rate,
        hourly-rate: hourly-rate,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (update-drone-location (drone-id uint) (location (string-ascii 100)))
  (let
    (
      (drone-data (unwrap! (get-drone drone-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner drone-data) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> (len location) u0) ERR-INVALID-PARAMS)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone-data { 
        location: location,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (rate-drone (drone-id uint) (rating uint))
  (let
    (
      (drone-data (unwrap! (get-drone drone-id) ERR-NOT-FOUND))
      (current-rating (get rating drone-data))
      (current-count (get rating-count drone-data))
      (new-count (+ current-count u1))
      (new-rating (/ (+ (* current-rating current-count) rating) new-count))
    )
    (asserts! (<= rating u5) ERR-INVALID-PARAMS)
    (asserts! (>= rating u1) ERR-INVALID-PARAMS)
    (asserts! (not (is-eq (get owner drone-data) tx-sender)) ERR-UNAUTHORIZED)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone-data { 
        rating: new-rating,
        rating-count: new-count,
        updated-at: stacks-block-height
      })
    )
    
    (ok new-rating)
  )
)

;; Private functions
(define-private (update-owner-profile (owner principal))
  (match (get-owner-profile owner)
    existing-profile
    (
      map-set owner-profiles
        { owner: owner }
        (merge existing-profile { 
          total-drones: (+ (get total-drones existing-profile) u1)
        })
    )
    (
      map-set owner-profiles
        { owner: owner }
        {
          total-drones: u1,
          active-leases: u0,
          completed-leases: u0,
          rating: u5,
          rating-count: u0,
          joined-at: stacks-block-height,
          verified: false
        }
    )
  )
)

;; Admin functions
(define-public (set-contract-active (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set contract-active active)
    (ok active)
  )
)

(define-public (set-min-owner-rating (rating uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (<= rating u5) ERR-INVALID-PARAMS)
    (var-set min-owner-rating rating)
    (ok rating)
  )
)
