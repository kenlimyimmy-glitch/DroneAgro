;; DroneAgro - Lease Manager Smart Contract
;; Handles lease agreements, payments, and dispute resolution

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-UNAUTHORIZED (err u203))
(define-constant ERR-INVALID-PARAMS (err u204))
(define-constant ERR-LEASE-ACTIVE (err u205))
(define-constant ERR-LEASE-EXPIRED (err u206))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u207))
(define-constant ERR-DRONE-NOT-AVAILABLE (err u208))
(define-constant ERR-LEASE-NOT-STARTED (err u209))
(define-constant ERR-LEASE-ALREADY-COMPLETED (err u210))

;; Lease status constants
(define-constant LEASE-PENDING u0)
(define-constant LEASE-ACTIVE u1)
(define-constant LEASE-COMPLETED u2)
(define-constant LEASE-CANCELLED u3)
(define-constant LEASE-DISPUTED u4)

;; Data Variables
(define-data-var next-lease-id uint u1)
(define-data-var contract-active bool true)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var dispute-window uint u1440) ;; ~10 days in blocks
(define-data-var escrow-release-delay uint u144) ;; ~1 day in blocks

;; Data Maps
(define-map leases
  { lease-id: uint }
  {
    drone-id: uint,
    lessee: principal,
    lessor: principal,
    start-block: uint,
    end-block: uint,
    lease-type: (string-ascii 20), ;; "hourly" or "daily"
    duration: uint,
    rate: uint,
    total-amount: uint,
    deposit-amount: uint,
    platform-fee: uint,
    status: uint,
    created-at: uint,
    updated-at: uint,
    completion-confirmed: bool,
    damage-claimed: bool
  }
)

(define-map lease-requirements
  { lease-id: uint }
  {
    task-description: (string-ascii 200),
    area-size: uint,
    location: (string-ascii 100),
    weather-conditions: (string-ascii 50),
    special-requirements: (string-ascii 150),
    equipment-needed: (list 5 (string-ascii 30))
  }
)

(define-map escrow-balances
  { lease-id: uint }
  {
    total-deposited: uint,
    lessor-claimable: uint,
    lessee-refundable: uint,
    platform-claimable: uint,
    dispute-locked: uint
  }
)

(define-map dispute-records
  { lease-id: uint }
  {
    initiated-by: principal,
    dispute-reason: (string-ascii 200),
    evidence-hash: (optional (string-ascii 64)),
    resolution-deadline: uint,
    resolved: bool,
    resolver: (optional principal),
    resolution-notes: (optional (string-ascii 200))
  }
)

(define-map lease-ratings
  { lease-id: uint }
  {
    lessee-rating: (optional uint),
    lessee-review: (optional (string-ascii 200)),
    lessor-rating: (optional uint),
    lessor-review: (optional (string-ascii 200)),
    service-quality: (optional uint),
    communication: (optional uint)
  }
)

;; Read-only functions
(define-read-only (get-lease (lease-id uint))
  (map-get? leases { lease-id: lease-id })
)

(define-read-only (get-lease-requirements (lease-id uint))
  (map-get? lease-requirements { lease-id: lease-id })
)

(define-read-only (get-escrow-balance (lease-id uint))
  (map-get? escrow-balances { lease-id: lease-id })
)

(define-read-only (get-dispute-record (lease-id uint))
  (map-get? dispute-records { lease-id: lease-id })
)

(define-read-only (get-lease-ratings (lease-id uint))
  (map-get? lease-ratings { lease-id: lease-id })
)

(define-read-only (get-next-lease-id)
  (var-get next-lease-id)
)

(define-read-only (get-platform-fee-rate)
  (var-get platform-fee-rate)
)

(define-read-only (calculate-lease-cost (rate uint) (duration uint) (lease-type (string-ascii 20)))
  (let 
    (
      (base-cost (* rate duration))
      (platform-fee (/ (* base-cost (var-get platform-fee-rate)) u10000))
      (deposit (/ base-cost u4)) ;; 25% deposit
    )
    {
      base-cost: base-cost,
      platform-fee: platform-fee,
      deposit: deposit,
      total-required: (+ base-cost platform-fee deposit)
    }
  )
)

(define-read-only (is-lease-active (lease-id uint))
  (match (get-lease lease-id)
    lease-data 
    (and 
      (is-eq (get status lease-data) LEASE-ACTIVE)
      (<= (get start-block lease-data) stacks-block-height)
      (> (get end-block lease-data) stacks-block-height)
    )
    false
  )
)

(define-read-only (is-lease-expired (lease-id uint))
  (match (get-lease lease-id)
    lease-data (> stacks-block-height (get end-block lease-data))
    false
  )
)

;; Public functions
(define-public (create-lease
  (drone-id uint)
  (lessor principal)
  (start-block uint)
  (lease-type (string-ascii 20))
  (duration uint)
  (rate uint)
  (task-description (string-ascii 200))
  (area-size uint)
  (location (string-ascii 100))
  (special-requirements (string-ascii 150))
)
  (let
    (
      (lease-id (var-get next-lease-id))
      (current-block stacks-block-height)
      (end-block (+ start-block duration))
      (cost-calc (calculate-lease-cost rate duration lease-type))
      (total-amount (get base-cost cost-calc))
      (platform-fee (get platform-fee cost-calc))
      (deposit (get deposit cost-calc))
      (total-required (get total-required cost-calc))
    )
    (asserts! (var-get contract-active) (err u999))
    (asserts! (> start-block current-block) ERR-INVALID-PARAMS)
    (asserts! (> duration u0) ERR-INVALID-PARAMS)
    (asserts! (> rate u0) ERR-INVALID-PARAMS)
    (asserts! (> (len task-description) u0) ERR-INVALID-PARAMS)
    (asserts! (not (is-eq tx-sender lessor)) ERR-UNAUTHORIZED)
    
    ;; Create lease record
    (map-set leases
      { lease-id: lease-id }
      {
        drone-id: drone-id,
        lessee: tx-sender,
        lessor: lessor,
        start-block: start-block,
        end-block: end-block,
        lease-type: lease-type,
        duration: duration,
        rate: rate,
        total-amount: total-amount,
        deposit-amount: deposit,
        platform-fee: platform-fee,
        status: LEASE-PENDING,
        created-at: current-block,
        updated-at: current-block,
        completion-confirmed: false,
        damage-claimed: false
      }
    )
    
    ;; Set lease requirements
    (map-set lease-requirements
      { lease-id: lease-id }
      {
        task-description: task-description,
        area-size: area-size,
        location: location,
        weather-conditions: "suitable",
        special-requirements: special-requirements,
        equipment-needed: (list)
      }
    )
    
    ;; Initialize escrow
    (map-set escrow-balances
      { lease-id: lease-id }
      {
        total-deposited: u0,
        lessor-claimable: u0,
        lessee-refundable: u0,
        platform-claimable: u0,
        dispute-locked: u0
      }
    )
    
    ;; Initialize ratings
    (map-set lease-ratings
      { lease-id: lease-id }
      {
        lessee-rating: none,
        lessee-review: none,
        lessor-rating: none,
        lessor-review: none,
        service-quality: none,
        communication: none
      }
    )
    
    (var-set next-lease-id (+ lease-id u1))
    
    (ok lease-id)
  )
)

(define-public (fund-lease (lease-id uint))
  (let
    (
      (lease-data (unwrap! (get-lease lease-id) ERR-NOT-FOUND))
      (escrow-data (unwrap! (get-escrow-balance lease-id) ERR-NOT-FOUND))
      (total-required (+ (get total-amount lease-data) (get platform-fee lease-data) (get deposit-amount lease-data)))
    )
    (asserts! (is-eq (get lessee lease-data) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status lease-data) LEASE-PENDING) ERR-LEASE-ACTIVE)
    
    ;; Transfer STX to contract escrow
    (try! (stx-transfer? total-required tx-sender (as-contract tx-sender)))
    
    ;; Update escrow balance
    (map-set escrow-balances
      { lease-id: lease-id }
      (merge escrow-data {
        total-deposited: total-required
      })
    )
    
    ;; Update lease status to active
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        status: LEASE-ACTIVE,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (complete-lease (lease-id uint))
  (let
    (
      (lease-data (unwrap! (get-lease lease-id) ERR-NOT-FOUND))
      (escrow-data (unwrap! (get-escrow-balance lease-id) ERR-NOT-FOUND))
    )
    (asserts! (or 
      (is-eq (get lessee lease-data) tx-sender)
      (is-eq (get lessor lease-data) tx-sender)
    ) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status lease-data) LEASE-ACTIVE) ERR-LEASE-NOT-STARTED)
    (asserts! (>= stacks-block-height (get end-block lease-data)) ERR-LEASE-ACTIVE)
    
    ;; Mark lease as completed
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        status: LEASE-COMPLETED,
        completion-confirmed: true,
        updated-at: stacks-block-height
      })
    )
    
    ;; Calculate distribution
    (let
      (
        (lessor-payment (get total-amount lease-data))
        (deposit-refund (get deposit-amount lease-data))
        (platform-fee (get platform-fee lease-data))
      )
      
      ;; Update escrow for release
      (map-set escrow-balances
        { lease-id: lease-id }
        (merge escrow-data {
          lessor-claimable: lessor-payment,
          lessee-refundable: deposit-refund,
          platform-claimable: platform-fee
        })
      )
    )
    
    (ok true)
  )
)

(define-public (claim-payment (lease-id uint))
  (let
    (
      (lease-data (unwrap! (get-lease lease-id) ERR-NOT-FOUND))
      (escrow-data (unwrap! (get-escrow-balance lease-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get status lease-data) LEASE-COMPLETED) ERR-LEASE-NOT-STARTED)
    (asserts! (> (+ (get updated-at lease-data) (var-get escrow-release-delay)) stacks-block-height) (err u400))
    
    (if (is-eq tx-sender (get lessor lease-data))
      ;; Lessor claiming payment
      (let 
        (
          (claimable-amount (get lessor-claimable escrow-data))
        )
        (asserts! (> claimable-amount u0) ERR-INSUFFICIENT-PAYMENT)
        
        ;; Transfer payment to lessor
        (try! (as-contract (stx-transfer? claimable-amount tx-sender (get lessor lease-data))))
        
        ;; Update escrow
        (map-set escrow-balances
          { lease-id: lease-id }
          (merge escrow-data {
            lessor-claimable: u0
          })
        )
        
        (ok claimable-amount)
      )
      
      (if (is-eq tx-sender (get lessee lease-data))
        ;; Lessee claiming deposit refund
        (let
          (
            (refund-amount (get lessee-refundable escrow-data))
          )
          (asserts! (> refund-amount u0) ERR-INSUFFICIENT-PAYMENT)
          
          ;; Transfer refund to lessee
          (try! (as-contract (stx-transfer? refund-amount tx-sender (get lessee lease-data))))
          
          ;; Update escrow
          (map-set escrow-balances
            { lease-id: lease-id }
            (merge escrow-data {
              lessee-refundable: u0
            })
          )
          
          (ok refund-amount)
        )
        ERR-UNAUTHORIZED
      )
    )
  )
)

(define-public (rate-lease
  (lease-id uint)
  (rating uint)
  (review (string-ascii 200))
  (service-quality uint)
  (communication uint)
)
  (let
    (
      (lease-data (unwrap! (get-lease lease-id) ERR-NOT-FOUND))
      (ratings-data (unwrap! (get-lease-ratings lease-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get status lease-data) LEASE-COMPLETED) ERR-LEASE-NOT-STARTED)
    (asserts! (<= rating u5) ERR-INVALID-PARAMS)
    (asserts! (>= rating u1) ERR-INVALID-PARAMS)
    (asserts! (<= service-quality u5) ERR-INVALID-PARAMS)
    (asserts! (<= communication u5) ERR-INVALID-PARAMS)
    
    (if (is-eq tx-sender (get lessee lease-data))
      ;; Lessee rating lessor
      (begin
        (map-set lease-ratings
          { lease-id: lease-id }
          (merge ratings-data {
            lessor-rating: (some rating),
            lessor-review: (some review),
            service-quality: (some service-quality),
            communication: (some communication)
          })
        )
        (ok true)
      )
      
      (if (is-eq tx-sender (get lessor lease-data))
        ;; Lessor rating lessee
        (begin
          (map-set lease-ratings
            { lease-id: lease-id }
            (merge ratings-data {
              lessee-rating: (some rating),
              lessee-review: (some review)
            })
          )
          (ok true)
        )
        ERR-UNAUTHORIZED
      )
    )
  )
)

(define-public (initiate-dispute (lease-id uint) (reason (string-ascii 200)))
  (let
    (
      (lease-data (unwrap! (get-lease lease-id) ERR-NOT-FOUND))
      (current-block stacks-block-height)
    )
    (asserts! (or
      (is-eq (get lessee lease-data) tx-sender)
      (is-eq (get lessor lease-data) tx-sender)
    ) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status lease-data) LEASE-ACTIVE) ERR-LEASE-NOT-STARTED)
    (asserts! (<= current-block (+ (get end-block lease-data) (var-get dispute-window))) ERR-LEASE-EXPIRED)
    
    ;; Update lease status
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        status: LEASE-DISPUTED,
        updated-at: current-block
      })
    )
    
    ;; Create dispute record
    (map-set dispute-records
      { lease-id: lease-id }
      {
        initiated-by: tx-sender,
        dispute-reason: reason,
        evidence-hash: none,
        resolution-deadline: (+ current-block u2880), ;; ~20 days
        resolved: false,
        resolver: none,
        resolution-notes: none
      }
    )
    
    (ok true)
  )
)

;; Admin functions
(define-public (set-platform-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (<= new-rate u1000) ERR-INVALID-PARAMS) ;; Max 10%
    (var-set platform-fee-rate new-rate)
    (ok new-rate)
  )
)

(define-public (set-contract-active (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set contract-active active)
    (ok active)
  )
)

