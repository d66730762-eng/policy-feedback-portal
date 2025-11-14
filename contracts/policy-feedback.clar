;; Policy Feedback Portal Smart Contract
;; Decentralized governance system for citizens to stake tokens on government proposals

;; =============================================================================
;; CONSTANTS
;; =============================================================================

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u1001))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u1002))
(define-constant ERR-PROPOSAL-NOT-ACTIVE (err u1003))
(define-constant ERR-INSUFFICIENT-BALANCE (err u1004))
(define-constant ERR-NO-STAKE-FOUND (err u1005))
(define-constant ERR-INVALID-AMOUNT (err u1006))
(define-constant ERR-PROPOSAL-EXPIRED (err u1007))
(define-constant ERR-ALREADY-STAKED (err u1008))
(define-constant ERR-INVALID-POSITION (err u1009))
(define-constant ERR-SAME-POSITION (err u1010))
(define-constant ERR-PROPOSAL-ACTIVE (err u1011))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MINIMUM-STAKE-AMOUNT u1000)
(define-constant MAXIMUM-PROPOSAL-DURATION u144) ;; ~24 hours in blocks

;; Position types
(define-constant POSITION-SUPPORT true)
(define-constant POSITION-OPPOSE false)

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Proposal data structure
(define-map proposals 
  { proposal-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    creator: principal,
    start-block: uint,
    end-block: uint,
    total-support: uint,
    total-opposition: uint,
    status: (string-ascii 20), ;; "active", "concluded", "cancelled"
    created-at: uint
  }
)

;; Individual stakes by user and proposal
(define-map stakes
  { proposal-id: uint, staker: principal }
  {
    amount: uint,
    position: bool, ;; true for support, false for oppose
    block-height: uint
  }
)

;; Authorized proposal creators
(define-map authorized-creators
  { creator: principal }
  { authorized: bool }
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var next-proposal-id uint u1)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-proposals-created uint u0)
(define-data-var system-active bool true)

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Validate if caller is contract admin
(define-private (is-contract-admin (caller principal))
  (is-eq caller (var-get contract-admin))
)

;; Validate if proposal exists and is active
(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal (and 
      (is-eq (get status proposal) "active")
      (<= stacks-block-height (get end-block proposal))
    )
    false
  )
)

;; Check if user is authorized to create proposals
(define-private (is-authorized-creator (creator principal))
  (default-to false 
    (get authorized 
      (map-get? authorized-creators { creator: creator })
    )
  )
)

;; Calculate voting power percentage for a proposal
(define-private (calculate-support-percentage (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal 
      (let
        (
          (support (get total-support proposal))
          (opposition (get total-opposition proposal))
          (total (+ support opposition))
        )
        (if (> total u0)
          (/ (* support u100) total)
          u50 ;; Default to 50% if no stakes
        )
      )
    u0
  )
)

;; Update proposal totals when stake is added
(define-private (update-proposal-totals (proposal-id uint) (amount uint) (position bool) (add bool))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
      (let
        (
          (current-support (get total-support proposal))
          (current-opposition (get total-opposition proposal))
          (new-support 
            (if position
              (if add (+ current-support amount) (- current-support amount))
              current-support
            )
          )
          (new-opposition 
            (if position
              current-opposition
              (if add (+ current-opposition amount) (- current-opposition amount))
            )
          )
        )
        (map-set proposals 
          { proposal-id: proposal-id }
          (merge proposal {
            total-support: new-support,
            total-opposition: new-opposition
          })
        )
        (ok true)
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Get user's stake on a specific proposal
(define-read-only (get-user-stake (proposal-id uint) (user principal))
  (map-get? stakes { proposal-id: proposal-id, staker: user })
)

;; Get proposal voting statistics
(define-read-only (get-proposal-stats (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
      (some {
        total-support: (get total-support proposal),
        total-opposition: (get total-opposition proposal),
        support-percentage: (calculate-support-percentage proposal-id),
        total-stakes: (+ (get total-support proposal) (get total-opposition proposal))
      })
    none
  )
)

;; Check if user has already staked on proposal
(define-read-only (has-user-staked (proposal-id uint) (user principal))
  (is-some (map-get? stakes { proposal-id: proposal-id, staker: user }))
)

;; Get contract information
(define-read-only (get-contract-info)
  {
    admin: (var-get contract-admin),
    next-proposal-id: (var-get next-proposal-id),
    total-proposals: (var-get total-proposals-created),
    system-active: (var-get system-active),
    minimum-stake: MINIMUM-STAKE-AMOUNT
  }
)

;; Check authorization status
(define-read-only (is-creator-authorized (creator principal))
  (is-authorized-creator creator)
)

;; =============================================================================
;; PUBLIC FUNCTIONS - ADMINISTRATIVE
;; =============================================================================

;; Set contract admin (only current admin)
(define-public (set-contract-admin (new-admin principal))
  (begin
    (asserts! (is-contract-admin tx-sender) ERR-NOT-AUTHORIZED)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

;; Authorize proposal creator
(define-public (authorize-creator (creator principal))
  (begin
    (asserts! (is-contract-admin tx-sender) ERR-NOT-AUTHORIZED)
    (map-set authorized-creators 
      { creator: creator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke proposal creator authorization
(define-public (revoke-creator-authorization (creator principal))
  (begin
    (asserts! (is-contract-admin tx-sender) ERR-NOT-AUTHORIZED)
    (map-set authorized-creators 
      { creator: creator }
      { authorized: false }
    )
    (ok true)
  )
)

;; Emergency system toggle
(define-public (toggle-system-status)
  (begin
    (asserts! (is-contract-admin tx-sender) ERR-NOT-AUTHORIZED)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - PROPOSAL MANAGEMENT
;; =============================================================================

;; Create new proposal
(define-public (create-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (duration-blocks uint)
  )
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (start-block stacks-block-height)
      (end-block (+ stacks-block-height duration-blocks))
    )
    (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-contract-admin tx-sender) (is-authorized-creator tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> duration-blocks u0) ERR-INVALID-AMOUNT)
    (asserts! (<= duration-blocks MAXIMUM-PROPOSAL-DURATION) ERR-INVALID-AMOUNT)
    
    ;; Create the proposal
    (map-set proposals 
      { proposal-id: proposal-id }
      {
        title: title,
        description: description,
        creator: tx-sender,
        start-block: start-block,
        end-block: end-block,
        total-support: u0,
        total-opposition: u0,
        status: "active",
        created-at: stacks-block-height
      }
    )
    
    ;; Update counters
    (var-set next-proposal-id (+ proposal-id u1))
    (var-set total-proposals-created (+ (var-get total-proposals-created) u1))
    
    (ok proposal-id)
  )
)

;; Conclude proposal (only creator or admin)
(define-public (conclude-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
      (begin
        (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
        (asserts! 
          (or 
            (is-eq tx-sender (get creator proposal))
            (is-contract-admin tx-sender)
          ) 
          ERR-NOT-AUTHORIZED
        )
        (asserts! (is-eq (get status proposal) "active") ERR-PROPOSAL-NOT-ACTIVE)
        
        (map-set proposals 
          { proposal-id: proposal-id }
          (merge proposal { status: "concluded" })
        )
        (ok true)
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; Cancel proposal (only creator or admin)
(define-public (cancel-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
      (begin
        (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
        (asserts! 
          (or 
            (is-eq tx-sender (get creator proposal))
            (is-contract-admin tx-sender)
          ) 
          ERR-NOT-AUTHORIZED
        )
        (asserts! (is-eq (get status proposal) "active") ERR-PROPOSAL-NOT-ACTIVE)
        
        (map-set proposals 
          { proposal-id: proposal-id }
          (merge proposal { status: "cancelled" })
        )
        (ok true)
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - STAKING
;; =============================================================================

;; Stake tokens on a proposal
(define-public (stake-tokens (proposal-id uint) (amount uint) (position bool))
  (let
    (
      (stake-key { proposal-id: proposal-id, staker: tx-sender })
      (existing-stake (map-get? stakes stake-key))
    )
    (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
    (asserts! (>= amount MINIMUM-STAKE-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (is-none existing-stake) ERR-ALREADY-STAKED)
    (asserts! (is-proposal-active proposal-id) ERR-PROPOSAL-NOT-ACTIVE)
    
    ;; Record the stake
    (map-set stakes 
      stake-key
      {
        amount: amount,
        position: position,
        block-height: stacks-block-height
      }
    )
    
    ;; Update proposal totals
    (try! (update-proposal-totals proposal-id amount position true))
    
    (ok true)
  )
)

;; Withdraw stake (only after proposal is concluded or cancelled)
(define-public (withdraw-stake (proposal-id uint))
  (let
    (
      (stake-key { proposal-id: proposal-id, staker: tx-sender })
      (stake-data (unwrap! (map-get? stakes stake-key) ERR-NO-STAKE-FOUND))
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
    )
    (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
    (asserts! 
      (or 
        (is-eq (get status proposal) "concluded")
        (is-eq (get status proposal) "cancelled")
      ) 
      ERR-PROPOSAL-ACTIVE
    )
    
    ;; Update proposal totals
    (try! (update-proposal-totals 
      proposal-id 
      (get amount stake-data) 
      (get position stake-data) 
      false
    ))
    
    ;; Remove the stake
    (map-delete stakes stake-key)
    
    (ok (get amount stake-data))
  )
)

;; Change stake position (withdraw and re-stake)
(define-public (change-stake-position (proposal-id uint) (new-position bool))
  (let
    (
      (stake-key { proposal-id: proposal-id, staker: tx-sender })
      (stake-data (unwrap! (map-get? stakes stake-key) ERR-NO-STAKE-FOUND))
      (current-position (get position stake-data))
      (stake-amount (get amount stake-data))
    )
    (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
    (asserts! (is-proposal-active proposal-id) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (not (is-eq current-position new-position)) ERR-SAME-POSITION)
    
    ;; Remove old position from totals
    (try! (update-proposal-totals proposal-id stake-amount current-position false))
    
    ;; Add new position to totals
    (try! (update-proposal-totals proposal-id stake-amount new-position true))
    
    ;; Update stake record
    (map-set stakes 
      stake-key
      (merge stake-data { 
        position: new-position,
        block-height: stacks-block-height 
      })
    )
    
    (ok true)
  )
)

