;; DAO Policy-Driven Proposals
;; Governance system for treasury movements backed by transparent policies

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u201))
(define-constant ERR-INVALID-INPUT (err u202))
(define-constant ERR-VOTING-CLOSED (err u203))
(define-constant ERR-ALREADY-VOTED (err u204))
(define-constant ERR-INSUFFICIENT-VOTES (err u205))

;; Proposal types
(define-constant PROPOSAL-DEVELOPER-GRANT u1)
(define-constant PROPOSAL-COMMUNITY-EVENT u2)
(define-constant PROPOSAL-LIQUIDITY-SBTIC u3)
(define-constant PROPOSAL-BUDGET-ALLOCATION u4)

;; Proposal states
(define-constant STATE-ACTIVE u1)
(define-constant STATE-PASSED u2)
(define-constant STATE-REJECTED u3)
(define-constant STATE-EXECUTED u4)

;; Policy templates
(define-map policies
  uint
  {
    name: (string-ascii 64),
    description: (string-ascii 256),
    max-amount: uint,
    voting-threshold: uint,
    created-at: uint
  }
)

;; Proposals linked to policies
(define-map proposals
  uint
  {
    proposer: principal,
    policy-id: uint,
    proposal-type: uint,
    requested-amount: uint,
    recipient: principal,
    description: (string-ascii 256),
    votes-for: uint,
    votes-against: uint,
    state: uint,
    created-at: uint,
    expires-at: uint
  }
)

;; Member votes on proposals
(define-map member-votes
  { proposal-id: uint, member: principal }
  { vote: bool, timestamp: uint }
)

;; Member voting power
(define-map member-power
  principal
  { voting-power: uint }
)

;; Data variables
(define-data-var next-proposal-id uint u1)
(define-data-var next-policy-id uint u1)
(define-data-var voting-period uint u288)

;; Read-only functions
(define-read-only (get-policy (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (has-voted (proposal-id uint) (member principal))
  (is-some (map-get? member-votes { proposal-id: proposal-id, member: member }))
)

(define-read-only (get-member-voting-power (member principal))
  (default-to { voting-power: u0 } (map-get? member-power member))
)

(define-read-only (proposal-passed (proposal-id uint))
  (match (get-proposal proposal-id)
    proposal
    (and
      (> (get votes-for proposal) (get votes-against proposal))
      (>= (get votes-for proposal) (/ (+ (get votes-for proposal) (get votes-against proposal)) u2))
    )
    false)
)

;; Public functions

;; Create policy template
(define-public (create-policy (name (string-ascii 64)) (description (string-ascii 256)) (max-amount uint) (voting-threshold uint))
  (let ((policy-id (var-get next-policy-id)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> max-amount u0) ERR-INVALID-INPUT)
    
    (map-set policies policy-id {
      name: name,
      description: description,
      max-amount: max-amount,
      voting-threshold: voting-threshold,
      created-at: stacks-block-height
    })
    
    (var-set next-policy-id (+ policy-id u1))
    (ok policy-id)
  )
)

;; Propose treasury movement
(define-public (create-proposal (policy-id uint) (proposal-type uint) (amount uint) (recipient principal) (description (string-ascii 256)))
  (let ((policy (unwrap! (map-get? policies policy-id) ERR-PROPOSAL-NOT-FOUND))
        (proposal-id (var-get next-proposal-id)))
    
    (asserts! (> amount u0) ERR-INVALID-INPUT)
    (asserts! (<= amount (get max-amount policy)) ERR-INVALID-INPUT)
    
    (map-set proposals proposal-id {
      proposer: tx-sender,
      policy-id: policy-id,
      proposal-type: proposal-type,
      requested-amount: amount,
      recipient: recipient,
      description: description,
      votes-for: u0,
      votes-against: u0,
      state: STATE-ACTIVE,
      created-at: stacks-block-height,
      expires-at: (+ stacks-block-height (var-get voting-period))
    })
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on proposal
(define-public (vote-proposal (proposal-id uint) (vote-for bool))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
        (member-power-data (get-member-voting-power tx-sender))
        (voting-power (get voting-power member-power-data)))
    
    (asserts! (is-eq (get state proposal) STATE-ACTIVE) ERR-VOTING-CLOSED)
    (asserts! (< stacks-block-height (get expires-at proposal)) ERR-VOTING-CLOSED)
    (asserts! (not (has-voted proposal-id tx-sender)) ERR-ALREADY-VOTED)
    (asserts! (> voting-power u0) ERR-NOT-AUTHORIZED)
    
    ;; Record vote
    (map-set member-votes
      { proposal-id: proposal-id, member: tx-sender }
      { vote: vote-for, timestamp: stacks-block-height }
    )
    
    ;; Update vote counts
    (if vote-for
      (map-set proposals proposal-id (merge proposal {
        votes-for: (+ (get votes-for proposal) voting-power)
      }))
      (map-set proposals proposal-id (merge proposal {
        votes-against: (+ (get votes-against proposal) voting-power)
      }))
    )
    
    (ok true)
  )
)

;; Finalize proposal
(define-public (finalize-proposal (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    
    (asserts! (>= stacks-block-height (get expires-at proposal)) ERR-VOTING-CLOSED)
    (asserts! (is-eq (get state proposal) STATE-ACTIVE) ERR-VOTING-CLOSED)
    
    (if (proposal-passed proposal-id)
      (map-set proposals proposal-id (merge proposal { state: STATE-PASSED }))
      (map-set proposals proposal-id (merge proposal { state: STATE-REJECTED }))
    )
    
    (ok (get state proposal))
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    
    (asserts! (is-eq (get state proposal) STATE-PASSED) ERR-NOT-AUTHORIZED)
    
    ;; Transfer funds to recipient
    (try! (stx-transfer? (get requested-amount proposal) (as-contract tx-sender) (get recipient proposal)))
    
    ;; Mark as executed
    (map-set proposals proposal-id (merge proposal { state: STATE-EXECUTED }))
    
    (ok true)
  )
)

;; Set member voting power
(define-public (set-member-voting-power (member principal) (power uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set member-power member { voting-power: power })
    (ok true)
  )
)