;; content-registry
;; Smart contract to store content hashes and origin metadata

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CONTENT-NOT-FOUND (err u101))
(define-constant ERR-CONTENT-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-CONTENT-TYPE (err u103))
(define-constant ERR-INVALID-HASH (err u104))
(define-constant ERR-INVALID-TIMESTAMP (err u105))

;; Content origin types
(define-constant CONTENT-TYPE-HUMAN u1)
(define-constant CONTENT-TYPE-AI u2)
(define-constant CONTENT-TYPE-MIXED u3)

;; Content status types
(define-constant STATUS-PENDING u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-REJECTED u3)

;; Data structures
(define-map content-registry 
    { content-hash: (buff 32) }
    {
        creator: principal,
        content-type: uint,
        status: uint,
        created-at: uint,
        updated-at: uint,
        description: (string-ascii 256),
        metadata-uri: (optional (string-ascii 512))
    }
)

(define-map creator-content-count
    { creator: principal }
    { count: uint }
)

(define-map content-by-creator
    { creator: principal, index: uint }
    { content-hash: (buff 32) }
)

;; Contract data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var total-content-count uint u0)
(define-data-var verification-enabled bool true)

;; Private functions

;; Validate content hash format (must be 32 bytes)
(define-private (is-valid-hash (hash (buff 32)))
    (is-eq (len hash) u32)
)

;; Validate content type
(define-private (is-valid-content-type (content-type uint))
    (or 
        (is-eq content-type CONTENT-TYPE-HUMAN)
        (or 
            (is-eq content-type CONTENT-TYPE-AI)
            (is-eq content-type CONTENT-TYPE-MIXED)
        )
    )
)

;; Check if caller is contract owner
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

;; Get creator's content count
(define-private (get-creator-count (creator principal))
    (default-to u0
        (get count (map-get? creator-content-count { creator: creator }))
    )
)

;; Increment creator's content count and add to index
(define-private (increment-creator-count (creator principal) (content-hash (buff 32)))
    (let ((current-count (get-creator-count creator)))
        (map-set creator-content-count 
            { creator: creator }
            { count: (+ current-count u1) }
        )
        (map-set content-by-creator
            { creator: creator, index: current-count }
            { content-hash: content-hash }
        )
    )
)

;; Public functions

;; Register new content with origin metadata
(define-public (register-content 
    (content-hash (buff 32))
    (content-type uint)
    (description (string-ascii 256))
    (metadata-uri (optional (string-ascii 512)))
    )
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Validate inputs
        (asserts! (is-valid-hash content-hash) ERR-INVALID-HASH)
        (asserts! (is-valid-content-type content-type) ERR-INVALID-CONTENT-TYPE)
        (asserts! (is-none (map-get? content-registry { content-hash: content-hash })) ERR-CONTENT-ALREADY-EXISTS)
        
        ;; Store content information
        (map-set content-registry
            { content-hash: content-hash }
            {
                creator: tx-sender,
                content-type: content-type,
                status: STATUS-PENDING,
                created-at: current-time,
                updated-at: current-time,
                description: description,
                metadata-uri: metadata-uri
            }
        )
        
        ;; Update counters and indexes
        (var-set total-content-count (+ (var-get total-content-count) u1))
        (increment-creator-count tx-sender content-hash)
        
        (ok content-hash)
    )
)

;; Retrieve content information by hash
(define-read-only (get-content-info (content-hash (buff 32)))
    (match (map-get? content-registry { content-hash: content-hash })
        content-info (ok content-info)
        ERR-CONTENT-NOT-FOUND
    )
)

;; Update content verification status (only contract owner)
(define-public (update-content-status 
    (content-hash (buff 32))
    (new-status uint)
    )
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (content-info (unwrap! (map-get? content-registry { content-hash: content-hash }) ERR-CONTENT-NOT-FOUND))
    )
        ;; Only contract owner can update status
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        
        ;; Update content status and timestamp
        (map-set content-registry
            { content-hash: content-hash }
            (merge content-info { 
                status: new-status,
                updated-at: current-time 
            })
        )
        
        (ok true)
    )
)

;; Get content by creator and index
(define-read-only (get-content-by-creator (creator principal) (index uint))
    (match (map-get? content-by-creator { creator: creator, index: index })
        content-ref (ok (get content-hash content-ref))
        ERR-CONTENT-NOT-FOUND
    )
)

;; Get creator's total content count
(define-read-only (get-creator-content-count (creator principal))
    (ok (get-creator-count creator))
)

;; Get total content count in the registry
(define-read-only (get-total-content-count)
    (ok (var-get total-content-count))
)

;; Check if content exists
(define-read-only (content-exists (content-hash (buff 32)))
    (ok (is-some (map-get? content-registry { content-hash: content-hash })))
)

;; Get content status
(define-read-only (get-content-status (content-hash (buff 32)))
    (match (map-get? content-registry { content-hash: content-hash })
        content-info (ok (get status content-info))
        ERR-CONTENT-NOT-FOUND
    )
)

;; Get content type
(define-read-only (get-content-type (content-hash (buff 32)))
    (match (map-get? content-registry { content-hash: content-hash })
        content-info (ok (get content-type content-info))
        ERR-CONTENT-NOT-FOUND
    )
)

;; Get content creator
(define-read-only (get-content-creator (content-hash (buff 32)))
    (match (map-get? content-registry { content-hash: content-hash })
        content-info (ok (get creator content-info))
        ERR-CONTENT-NOT-FOUND
    )
)

;; Update contract owner (only current owner)
(define-public (update-contract-owner (new-owner principal))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

;; Get contract owner
(define-read-only (get-contract-owner)
    (ok (var-get contract-owner))
)

;; Toggle verification requirement
(define-public (set-verification-enabled (enabled bool))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (var-set verification-enabled enabled)
        (ok true)
    )
)

;; Check if verification is enabled
(define-read-only (is-verification-enabled)
    (ok (var-get verification-enabled))
)
