;; title: ip-registry
;; version: 1.0.0
;; summary: Records intellectual property with cryptographic proof of creation date
;; description: This contract manages IP registration, tracking, and verification

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_PARAMS (err u102))
(define-constant ERR_IP_EXISTS (err u103))
(define-constant ERR_INVALID_CATEGORY (err u104))

;; Category constants
(define-constant CATEGORY_PATENT u1)
(define-constant CATEGORY_TRADEMARK u2)
(define-constant CATEGORY_COPYRIGHT u3)

;; data vars
(define-data-var next-ip-id uint u1)
(define-data-var total-registered uint u0)

;; data maps
(define-map ip-records
  uint ;; IP ID
  {
    title: (string-ascii 256),
    description: (string-ascii 1024),
    category: uint,
    creator: principal,
    creation-time: uint,
    creation-block: uint,
    hash: (buff 32),
    is-active: bool
  }
)

(define-map ip-by-hash
  (buff 32) ;; Content hash
  uint ;; IP ID
)

(define-map creator-ips
  principal ;; Creator address
  (list 100 uint) ;; List of IP IDs
)

(define-map category-count
  uint ;; Category
  uint ;; Count
)

;; public functions

;; Register new intellectual property
(define-public (register-ip (title (string-ascii 256)) (description (string-ascii 1024)) (category uint))
  (let (
    (ip-id (var-get next-ip-id))
    (content-hash (keccak256 (concat (unwrap-panic (to-consensus-buff? title)) (unwrap-panic (to-consensus-buff? description)))))
    (caller tx-sender)
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
  )
    ;; Validate category
    (asserts! (or (is-eq category CATEGORY_PATENT) 
                  (or (is-eq category CATEGORY_TRADEMARK) 
                      (is-eq category CATEGORY_COPYRIGHT))) ERR_INVALID_CATEGORY)
    
    ;; Check if content already exists
    (asserts! (is-none (map-get? ip-by-hash content-hash)) ERR_IP_EXISTS)
    
    ;; Validate inputs
    (asserts! (> (len title) u0) ERR_INVALID_PARAMS)
    (asserts! (> (len description) u0) ERR_INVALID_PARAMS)
    
    ;; Store IP record
    (map-set ip-records ip-id {
      title: title,
      description: description,
      category: category,
      creator: caller,
      creation-time: current-time,
      creation-block: stacks-block-height,
      hash: content-hash,
      is-active: true
    })
    
    ;; Map hash to IP ID
    (map-set ip-by-hash content-hash ip-id)
    
    ;; Update creator's IP list
    (let ((current-ips (default-to (list) (map-get? creator-ips caller))))
      (map-set creator-ips caller (unwrap-panic (as-max-len? (append current-ips ip-id) u100)))
    )
    
    ;; Update category count
    (let ((current-count (default-to u0 (map-get? category-count category))))
      (map-set category-count category (+ current-count u1))
    )
    
    ;; Update counters
    (var-set next-ip-id (+ ip-id u1))
    (var-set total-registered (+ (var-get total-registered) u1))
    
    (print {
      event: "ip-registered",
      ip-id: ip-id,
      creator: caller,
      title: title,
      category: category,
      block: stacks-block-height
    })
    
    (ok ip-id)
  )
)

;; Update IP status (deactivate/reactivate)
(define-public (update-ip-status (ip-id uint) (active bool))
  (let ((ip-record (unwrap! (map-get? ip-records ip-id) ERR_NOT_FOUND)))
    ;; Only creator can update status
    (asserts! (is-eq tx-sender (get creator ip-record)) ERR_UNAUTHORIZED)
    
    ;; Update the record
    (map-set ip-records ip-id (merge ip-record { is-active: active }))
    
    (print {
      event: "ip-status-updated",
      ip-id: ip-id,
      active: active,
      updater: tx-sender
    })
    
    (ok true)
  )
)

;; Verify IP authenticity
(define-public (verify-authenticity (ip-id uint) (provided-hash (buff 32)))
  (let ((ip-record (unwrap! (map-get? ip-records ip-id) ERR_NOT_FOUND)))
    (asserts! (is-eq (get hash ip-record) provided-hash) (err u105))
    
    (print {
      event: "ip-verified",
      ip-id: ip-id,
      verifier: tx-sender
    })
    
    (ok true)
  )
)

;; read only functions

;; Get IP record by ID
(define-read-only (get-ip-record (ip-id uint))
  (map-get? ip-records ip-id)
)

;; Get IP ID by content hash
(define-read-only (get-ip-by-hash (content-hash (buff 32)))
  (map-get? ip-by-hash content-hash)
)

;; Get creator's IP list
(define-read-only (get-creator-ips (creator principal))
  (default-to (list) (map-get? creator-ips creator))
)

;; Get category count
(define-read-only (get-category-count (category uint))
  (default-to u0 (map-get? category-count category))
)

;; Get total registered IPs
(define-read-only (get-total-registered)
  (var-get total-registered)
)

;; Get next IP ID
(define-read-only (get-next-ip-id)
  (var-get next-ip-id)
)

;; Check if IP exists
(define-read-only (ip-exists (ip-id uint))
  (is-some (map-get? ip-records ip-id))
)

;; Check if content hash exists
(define-read-only (content-exists (content-hash (buff 32)))
  (is-some (map-get? ip-by-hash content-hash))
)

;; Get IP creation info
(define-read-only (get-ip-creation-info (ip-id uint))
  (match (map-get? ip-records ip-id)
    record (some {
      creator: (get creator record),
      creation-time: (get creation-time record),
      creation-block: (get creation-block record),
      hash: (get hash record)
    })
    none
  )
)

;; Check if user is IP creator
(define-read-only (is-ip-creator (ip-id uint) (user principal))
  (match (map-get? ip-records ip-id)
    record (is-eq user (get creator record))
    false
  )
)

;; Get IP basic info (public data)
(define-read-only (get-ip-basic-info (ip-id uint))
  (match (map-get? ip-records ip-id)
    record (some {
      title: (get title record),
      category: (get category record),
      creator: (get creator record),
      creation-block: (get creation-block record),
      is-active: (get is-active record)
    })
    none
  )
)

;; private functions

;; Generate content hash for comparison
(define-private (generate-content-hash (title (string-ascii 256)) (description (string-ascii 1024)))
  (keccak256 (concat (unwrap-panic (to-consensus-buff? title)) 
                     (unwrap-panic (to-consensus-buff? description))))
)

;; Validate category
(define-private (is-valid-category (category uint))
  (or (is-eq category CATEGORY_PATENT) 
      (or (is-eq category CATEGORY_TRADEMARK) 
          (is-eq category CATEGORY_COPYRIGHT)))
)
