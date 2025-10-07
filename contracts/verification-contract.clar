;; verification-contract
;; Smart contract to provide authenticity verification for uploaded content

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-VERIFICATION-NOT-FOUND (err u201))
(define-constant ERR-VERIFICATION-EXISTS (err u202))
(define-constant ERR-INVALID-CONFIDENCE (err u203))
(define-constant ERR-INVALID-RESULT (err u204))
(define-constant ERR-CONTENT-NOT-FOUND (err u205))
(define-constant ERR-INVALID-VERIFIER (err u206))

;; Verification result types
(define-constant RESULT-HUMAN u1)
(define-constant RESULT-AI u2)
(define-constant RESULT-MIXED u3)
(define-constant RESULT-UNKNOWN u4)

;; Verification status types
(define-constant VERIFICATION-PENDING u1)
(define-constant VERIFICATION-COMPLETED u2)
(define-constant VERIFICATION-DISPUTED u3)

;; Minimum confidence score (0-100)
(define-constant MIN-CONFIDENCE u0)
(define-constant MAX-CONFIDENCE u100)

;; Data structures
(define-map verification-results
    { content-hash: (buff 32), verifier: principal }
    {
        result: uint,
        confidence: uint,
        status: uint,
        verified-at: uint,
        evidence-uri: (optional (string-ascii 512)),
        notes: (optional (string-ascii 1024))
    }
)

(define-map verification-requests
    { request-id: uint }
    {
        content-hash: (buff 32),
        requester: principal,
        requested-at: uint,
        priority: uint,
        reward: uint,
        status: uint
    }
)

(define-map verifier-reputation
    { verifier: principal }
    {
        total-verifications: uint,
        accuracy-score: uint,
        last-verification: uint,
        is-authorized: bool
    }
)

(define-map content-verification-summary
    { content-hash: (buff 32) }
    {
        total-verifications: uint,
        human-votes: uint,
        ai-votes: uint,
        mixed-votes: uint,
        avg-confidence: uint,
        final-result: (optional uint)
    }
)

;; Contract data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-request-id uint u1)
(define-data-var min-verifications-required uint u3)
(define-data-var verification-threshold uint u70)
(define-data-var authorized-verifiers-only bool false)

;; Private functions

;; Check if caller is contract owner
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

;; Validate confidence score (0-100)
(define-private (is-valid-confidence (confidence uint))
    (and (>= confidence MIN-CONFIDENCE) (<= confidence MAX-CONFIDENCE))
)

;; Validate verification result
(define-private (is-valid-result (result uint))
    (or 
        (is-eq result RESULT-HUMAN)
        (or 
            (is-eq result RESULT-AI)
            (or
                (is-eq result RESULT-MIXED)
                (is-eq result RESULT-UNKNOWN)
            )
        )
    )
)

;; Check if verifier is authorized
(define-private (is-authorized-verifier (verifier principal))
    (if (var-get authorized-verifiers-only)
        (default-to false 
            (get is-authorized (map-get? verifier-reputation { verifier: verifier }))
        )
        true
    )
)

;; Update verifier reputation
(define-private (update-verifier-reputation (verifier principal))
    (let (
        (current-rep (default-to 
            { total-verifications: u0, accuracy-score: u100, last-verification: u0, is-authorized: true }
            (map-get? verifier-reputation { verifier: verifier })
        ))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        (map-set verifier-reputation
            { verifier: verifier }
            (merge current-rep {
                total-verifications: (+ (get total-verifications current-rep) u1),
                last-verification: current-time
            })
        )
    )
)

;; Calculate weighted average confidence
(define-private (calculate-avg-confidence (total uint) (new-conf uint) (count uint))
    (if (is-eq count u0)
        new-conf
        (/ (+ total new-conf) (+ count u1))
    )
)

;; Public functions

;; Verify content authenticity against registry
(define-public (verify-content
    (content-hash (buff 32))
    (result uint)
    (confidence uint)
    (evidence-uri (optional (string-ascii 512)))
    (notes (optional (string-ascii 1024)))
    )
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (verification-key { content-hash: content-hash, verifier: tx-sender })
    )
        ;; Validate inputs
        (asserts! (is-authorized-verifier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-result result) ERR-INVALID-RESULT)
        (asserts! (is-valid-confidence confidence) ERR-INVALID-CONFIDENCE)
        (asserts! (is-none (map-get? verification-results verification-key)) ERR-VERIFICATION-EXISTS)
        
        ;; Store verification result
        (map-set verification-results
            verification-key
            {
                result: result,
                confidence: confidence,
                status: VERIFICATION-COMPLETED,
                verified-at: current-time,
                evidence-uri: evidence-uri,
                notes: notes
            }
        )
        
        ;; Update content verification summary
        (let (
            (summary (default-to
                { total-verifications: u0, human-votes: u0, ai-votes: u0, mixed-votes: u0, avg-confidence: u0, final-result: none }
                (map-get? content-verification-summary { content-hash: content-hash })
            ))
        )
            (map-set content-verification-summary
                { content-hash: content-hash }
                (merge summary {
                    total-verifications: (+ (get total-verifications summary) u1),
                    human-votes: (+ (get human-votes summary) (if (is-eq result RESULT-HUMAN) u1 u0)),
                    ai-votes: (+ (get ai-votes summary) (if (is-eq result RESULT-AI) u1 u0)),
                    mixed-votes: (+ (get mixed-votes summary) (if (is-eq result RESULT-MIXED) u1 u0)),
                    avg-confidence: (calculate-avg-confidence 
                        (get avg-confidence summary)
                        confidence
                        (get total-verifications summary)
                    )
                })
            )
        )
        
        ;; Update verifier reputation
        (update-verifier-reputation tx-sender)
        
        (ok true)
    )
)

;; Retrieve verification result for specific verifier
(define-read-only (get-verification-result (content-hash (buff 32)) (verifier principal))
    (match (map-get? verification-results { content-hash: content-hash, verifier: verifier })
        result (ok result)
        ERR-VERIFICATION-NOT-FOUND
    )
)

;; Submit new verification request
(define-public (submit-verification-request
    (content-hash (buff 32))
    (priority uint)
    (reward uint)
    )
    (let (
        (request-id (var-get next-request-id))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Store verification request
        (map-set verification-requests
            { request-id: request-id }
            {
                content-hash: content-hash,
                requester: tx-sender,
                requested-at: current-time,
                priority: priority,
                reward: reward,
                status: VERIFICATION-PENDING
            }
        )
        
        ;; Increment request ID
        (var-set next-request-id (+ request-id u1))
        
        (ok request-id)
    )
)

;; Update verification confidence score
(define-public (update-verification-confidence
    (content-hash (buff 32))
    (new-confidence uint)
    )
    (let (
        (verification-key { content-hash: content-hash, verifier: tx-sender })
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (verification (unwrap! (map-get? verification-results verification-key) ERR-VERIFICATION-NOT-FOUND))
    )
        ;; Validate inputs
        (asserts! (is-valid-confidence new-confidence) ERR-INVALID-CONFIDENCE)
        
        ;; Update confidence score
        (map-set verification-results
            verification-key
            (merge verification { confidence: new-confidence })
        )
        
        (ok true)
    )
)

;; Get content verification summary
(define-read-only (get-content-verification-summary (content-hash (buff 32)))
    (match (map-get? content-verification-summary { content-hash: content-hash })
        summary (ok summary)
        ERR-CONTENT-NOT-FOUND
    )
)

;; Get verification request details
(define-read-only (get-verification-request (request-id uint))
    (match (map-get? verification-requests { request-id: request-id })
        request (ok request)
        ERR-VERIFICATION-NOT-FOUND
    )
)

;; Get verifier reputation
(define-read-only (get-verifier-reputation (verifier principal))
    (match (map-get? verifier-reputation { verifier: verifier })
        reputation (ok reputation)
        ERR-INVALID-VERIFIER
    )
)

;; Authorize verifier (only contract owner)
(define-public (authorize-verifier (verifier principal))
    (let (
        (current-rep (default-to
            { total-verifications: u0, accuracy-score: u100, last-verification: u0, is-authorized: false }
            (map-get? verifier-reputation { verifier: verifier })
        ))
    )
        ;; Only contract owner can authorize verifiers
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        
        (map-set verifier-reputation
            { verifier: verifier }
            (merge current-rep { is-authorized: true })
        )
        
        (ok true)
    )
)

;; Revoke verifier authorization (only contract owner)
(define-public (revoke-verifier (verifier principal))
    (let (
        (current-rep (unwrap! (map-get? verifier-reputation { verifier: verifier }) ERR-INVALID-VERIFIER))
    )
        ;; Only contract owner can revoke verifiers
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        
        (map-set verifier-reputation
            { verifier: verifier }
            (merge current-rep { is-authorized: false })
        )
        
        (ok true)
    )
)

;; Set minimum verifications required for consensus
(define-public (set-min-verifications (min-verifications uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (var-set min-verifications-required min-verifications)
        (ok true)
    )
)

;; Set verification threshold percentage
(define-public (set-verification-threshold (threshold uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (<= threshold MAX-CONFIDENCE) ERR-INVALID-CONFIDENCE)
        (var-set verification-threshold threshold)
        (ok true)
    )
)

;; Toggle authorized verifiers only mode
(define-public (set-authorized-verifiers-only (enabled bool))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (var-set authorized-verifiers-only enabled)
        (ok true)
    )
)

;; Get contract configuration
(define-read-only (get-contract-config)
    (ok {
        owner: (var-get contract-owner),
        min-verifications-required: (var-get min-verifications-required),
        verification-threshold: (var-get verification-threshold),
        authorized-verifiers-only: (var-get authorized-verifiers-only),
        next-request-id: (var-get next-request-id)
    })
)

;; Update contract owner (only current owner)
(define-public (update-contract-owner (new-owner principal))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)
