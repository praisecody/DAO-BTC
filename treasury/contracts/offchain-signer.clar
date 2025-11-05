;; Off-Chain Signer Orchestration
;; Monitors approved proposals and coordinates Bitcoin multisig transactions

(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u200))
(define-constant err-proposal-not-found (err u201))
(define-constant err-already-signed (err u202))
(define-constant err-not-approved (err u203))
(define-constant err-invalid-signer (err u204))
(define-constant err-threshold-not-met (err u205))

(define-data-var proposal-counter uint u0)
(define-data-var required-signatures uint u3)

(define-map approved-proposals
    uint
    {
        btc-destination: (string-ascii 64),
        amount-sats: uint,
        approved-at: uint,
        executed: bool,
        signature-count: uint
    }
)

(define-map watchtower-signers
    principal
    {
        active: bool,
        total-signed: uint,
        registered-at: uint
    }
)

(define-map proposal-signatures
    {proposal-id: uint, signer: principal}
    {
        signed-at: uint,
        btc-signature: (string-ascii 128)
    }
)

(define-map signer-queue
    uint
    {
        proposal-id: uint,
        queued-at: uint,
        status: (string-ascii 20)
    }
)

(define-data-var queue-counter uint u0)

(define-public (register-watchtower (signer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
        (map-set watchtower-signers signer {
            active: true,
            total-signed: u0,
            registered-at: stacks-block-height
        })
        (ok true)
    )
)

(define-public (queue-approved-proposal (proposal-id uint) (btc-destination (string-ascii 64)) (amount-sats uint))
    (let
        (
            (queue-id (var-get queue-counter))
        )
        (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
        (map-set approved-proposals proposal-id {
            btc-destination: btc-destination,
            amount-sats: amount-sats,
            approved-at: stacks-block-height,
            executed: false,
            signature-count: u0
        })
        (map-set signer-queue queue-id {
            proposal-id: proposal-id,
            queued-at: stacks-block-height,
            status: "pending"
        })
        (var-set queue-counter (+ queue-id u1))
        (ok proposal-id)
    )
)

(define-public (submit-signature (proposal-id uint) (btc-signature (string-ascii 128)))
    (let
        (
            (proposal (unwrap! (map-get? approved-proposals proposal-id) err-proposal-not-found))
            (signer-info (unwrap! (map-get? watchtower-signers tx-sender) err-invalid-signer))
            (current-sigs (get signature-count proposal))
        )
        (asserts! (get active signer-info) err-not-authorized)
        (asserts! (not (get executed proposal)) err-not-approved)
        (asserts! (is-none (map-get? proposal-signatures {proposal-id: proposal-id, signer: tx-sender})) err-already-signed)
        
        (map-set proposal-signatures {proposal-id: proposal-id, signer: tx-sender} {
            signed-at: stacks-block-height,
            btc-signature: btc-signature
        })
        
        (map-set approved-proposals proposal-id 
            (merge proposal {signature-count: (+ current-sigs u1)})
        )
        
        (map-set watchtower-signers tx-sender
            (merge signer-info {total-signed: (+ (get total-signed signer-info) u1)})
        )
        
        (ok true)
    )
)

(define-public (mark-executed (proposal-id uint))
    (let
        (
            (proposal (unwrap! (map-get? approved-proposals proposal-id) err-proposal-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
        (asserts! (>= (get signature-count proposal) (var-get required-signatures)) err-threshold-not-met)
        
        (map-set approved-proposals proposal-id 
            (merge proposal {executed: true})
        )
        (ok true)
    )
)

(define-read-only (get-proposal-status (proposal-id uint))
    (map-get? approved-proposals proposal-id)
)

(define-read-only (get-signer-info (signer principal))
    (map-get? watchtower-signers signer)
)

(define-read-only (check-signature (proposal-id uint) (signer principal))
    (map-get? proposal-signatures {proposal-id: proposal-id, signer: signer})
)

(define-read-only (is-ready-for-execution (proposal-id uint))
    (match (map-get? approved-proposals proposal-id)
        proposal (ok (and 
            (>= (get signature-count proposal) (var-get required-signatures))
            (not (get executed proposal))
        ))
        (err err-proposal-not-found)
    )
)

(define-read-only (get-pending-proposals)
    (ok (var-get queue-counter))
)

(define-public (update-signature-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
        (var-set required-signatures new-threshold)
        (ok true)
    )
)