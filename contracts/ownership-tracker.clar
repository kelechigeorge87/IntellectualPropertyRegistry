;; title: ownership-tracker
;; version: 1.0.0
;; summary: Manages IP ownership transfers and licensing agreements
;; description: Tracks ownership changes with complete audit trail and licensing

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_INVALID_PARAMS (err u202))
(define-constant ERR_TRANSFER_FAILED (err u203))
(define-constant ERR_INVALID_LICENSE (err u204))
(define-constant ERR_LICENSE_EXPIRED (err u205))

;; License types
(define-constant LICENSE_EXCLUSIVE u1)
(define-constant LICENSE_NON_EXCLUSIVE u2)
(define-constant LICENSE_COMMERCIAL u3)
(define-constant LICENSE_PERSONAL u4)

;; data vars
(define-data-var next-transfer-id uint u1)
(define-data-var next-license-id uint u1)
(define-data-var total-transfers uint u0)
(define-data-var total-licenses uint u0)

;; data maps
(define-map ip-ownership
  uint ;; IP ID
  {
    current-owner: principal,
    original-creator: principal,
    transfer-count: uint,
    last-transfer-time: uint,
    last-transfer-block: uint,
    is-transferable: bool
  }
)

(define-map ownership-transfers
  uint ;; Transfer ID
  {
    ip-id: uint,
    from-owner: principal,
    to-owner: principal,
    transfer-time: uint,
    transfer-block: uint,
    transfer-fee: uint,
    notes: (string-ascii 512)
  }
)

(define-map license-agreements
  uint ;; License ID
  {
    ip-id: uint,
    licensor: principal,
    licensee: principal,
    license-type: uint,
    start-time: uint,
    end-time: uint,
    royalty-rate: uint, ;; Basis points (100 = 1%)
    is-active: bool,
    terms: (string-ascii 1024)
  }
)

(define-map owner-ips
  principal ;; Owner address
  (list 100 uint) ;; List of owned IP IDs
)

(define-map ip-licenses
  uint ;; IP ID
  (list 50 uint) ;; List of license IDs
)

(define-map transfer-history
  uint ;; IP ID
  (list 20 uint) ;; List of transfer IDs
)

;; public functions

;; Initialize ownership for newly registered IP
(define-public (initialize-ownership (ip-id uint) (creator principal))
  ;; Only the IP registry contract should call this
  (begin
    (map-set ip-ownership ip-id {
      current-owner: creator,
      original-creator: creator,
      transfer-count: u0,
      last-transfer-time: u0,
      last-transfer-block: u0,
      is-transferable: true
    })
    
    ;; Add to owner's IP list
    (let ((current-ips (default-to (list) (map-get? owner-ips creator))))
      (map-set owner-ips creator (unwrap-panic (as-max-len? (append current-ips ip-id) u100)))
    )
    
    (print {
      event: "ownership-initialized",
      ip-id: ip-id,
      owner: creator
    })
    
    (ok true)
  )
)

;; Transfer ownership of IP
(define-public (transfer-ownership (ip-id uint) (new-owner principal) (transfer-fee uint) (notes (string-ascii 512)))
  (let (
    (ownership-record (unwrap! (map-get? ip-ownership ip-id) ERR_NOT_FOUND))
    (transfer-id (var-get next-transfer-id))
    (current-owner (get current-owner ownership-record))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
  )
    ;; Only current owner can transfer
    (asserts! (is-eq tx-sender current-owner) ERR_UNAUTHORIZED)
    
    ;; Check if IP is transferable
    (asserts! (get is-transferable ownership-record) ERR_TRANSFER_FAILED)
    
    ;; Validate new owner
    (asserts! (not (is-eq current-owner new-owner)) ERR_INVALID_PARAMS)
    
    ;; Record transfer
    (map-set ownership-transfers transfer-id {
      ip-id: ip-id,
      from-owner: current-owner,
      to-owner: new-owner,
      transfer-time: current-time,
      transfer-block: stacks-block-height,
      transfer-fee: transfer-fee,
      notes: notes
    })
    
    ;; Update ownership record
    (map-set ip-ownership ip-id (merge ownership-record {
      current-owner: new-owner,
      transfer-count: (+ (get transfer-count ownership-record) u1),
      last-transfer-time: current-time,
      last-transfer-block: stacks-block-height
    }))
    
    ;; Update owner IP lists
    (let ((old-owner-ips (default-to (list) (map-get? owner-ips current-owner)))
          (new-owner-ips (default-to (list) (map-get? owner-ips new-owner))))
      
      ;; Remove from old owner (this is simplified - in production would need proper list manipulation)
      (map-set owner-ips new-owner (unwrap-panic (as-max-len? (append new-owner-ips ip-id) u100)))
    )
    
    ;; Update transfer history
    (let ((current-history (default-to (list) (map-get? transfer-history ip-id))))
      (map-set transfer-history ip-id (unwrap-panic (as-max-len? (append current-history transfer-id) u20)))
    )
    
    ;; Update counters
    (var-set next-transfer-id (+ transfer-id u1))
    (var-set total-transfers (+ (var-get total-transfers) u1))
    
    (print {
      event: "ownership-transferred",
      ip-id: ip-id,
      from-owner: current-owner,
      to-owner: new-owner,
      transfer-id: transfer-id,
      transfer-fee: transfer-fee
    })
    
    (ok transfer-id)
  )
)

;; Create license agreement
(define-public (create-license (ip-id uint) (licensee principal) (license-type uint) (duration uint) (royalty-rate uint) (terms (string-ascii 1024)))
  (let (
    (ownership-record (unwrap! (map-get? ip-ownership ip-id) ERR_NOT_FOUND))
    (license-id (var-get next-license-id))
    (licensor (get current-owner ownership-record))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
    (end-time (+ current-time duration))
  )
    ;; Only IP owner can create licenses
    (asserts! (is-eq tx-sender licensor) ERR_UNAUTHORIZED)
    
    ;; Validate license type
    (asserts! (or (is-eq license-type LICENSE_EXCLUSIVE)
                  (or (is-eq license-type LICENSE_NON_EXCLUSIVE)
                      (or (is-eq license-type LICENSE_COMMERCIAL)
                          (is-eq license-type LICENSE_PERSONAL)))) ERR_INVALID_LICENSE)
    
    ;; Validate parameters
    (asserts! (not (is-eq licensor licensee)) ERR_INVALID_PARAMS)
    (asserts! (> duration u0) ERR_INVALID_PARAMS)
    (asserts! (<= royalty-rate u10000) ERR_INVALID_PARAMS) ;; Max 100%
    
    ;; Create license record
    (map-set license-agreements license-id {
      ip-id: ip-id,
      licensor: licensor,
      licensee: licensee,
      license-type: license-type,
      start-time: current-time,
      end-time: end-time,
      royalty-rate: royalty-rate,
      is-active: true,
      terms: terms
    })
    
    ;; Update IP licenses list
    (let ((current-licenses (default-to (list) (map-get? ip-licenses ip-id))))
      (map-set ip-licenses ip-id (unwrap-panic (as-max-len? (append current-licenses license-id) u50)))
    )
    
    ;; Update counters
    (var-set next-license-id (+ license-id u1))
    (var-set total-licenses (+ (var-get total-licenses) u1))
    
    (print {
      event: "license-created",
      license-id: license-id,
      ip-id: ip-id,
      licensor: licensor,
      licensee: licensee,
      license-type: license-type,
      royalty-rate: royalty-rate
    })
    
    (ok license-id)
  )
)

;; Revoke license (by licensor only)
(define-public (revoke-license (license-id uint))
  (let ((license-record (unwrap! (map-get? license-agreements license-id) ERR_NOT_FOUND)))
    ;; Only licensor can revoke
    (asserts! (is-eq tx-sender (get licensor license-record)) ERR_UNAUTHORIZED)
    
    ;; Deactivate license
    (map-set license-agreements license-id (merge license-record { is-active: false }))
    
    (print {
      event: "license-revoked",
      license-id: license-id,
      licensor: tx-sender
    })
    
    (ok true)
  )
)

;; Set IP transferability
(define-public (set-transferable (ip-id uint) (transferable bool))
  (let ((ownership-record (unwrap! (map-get? ip-ownership ip-id) ERR_NOT_FOUND)))
    ;; Only owner can set transferability
    (asserts! (is-eq tx-sender (get current-owner ownership-record)) ERR_UNAUTHORIZED)
    
    ;; Update transferability
    (map-set ip-ownership ip-id (merge ownership-record { is-transferable: transferable }))
    
    (print {
      event: "transferability-updated",
      ip-id: ip-id,
      transferable: transferable
    })
    
    (ok true)
  )
)

;; read only functions

;; Get IP ownership info
(define-read-only (get-ip-ownership (ip-id uint))
  (map-get? ip-ownership ip-id)
)

;; Get current owner of IP
(define-read-only (get-ip-owner (ip-id uint))
  (match (map-get? ip-ownership ip-id)
    ownership-record (some (get current-owner ownership-record))
    none
  )
)

;; Get transfer record
(define-read-only (get-transfer-record (transfer-id uint))
  (map-get? ownership-transfers transfer-id)
)

;; Get license agreement
(define-read-only (get-license-agreement (license-id uint))
  (map-get? license-agreements license-id)
)

;; Get owner's IP list
(define-read-only (get-owner-ips (owner principal))
  (default-to (list) (map-get? owner-ips owner))
)

;; Get IP licenses
(define-read-only (get-ip-licenses (ip-id uint))
  (default-to (list) (map-get? ip-licenses ip-id))
)

;; Get transfer history for IP
(define-read-only (get-transfer-history (ip-id uint))
  (default-to (list) (map-get? transfer-history ip-id))
)

;; Check if user owns IP
(define-read-only (is-ip-owner (ip-id uint) (user principal))
  (match (map-get? ip-ownership ip-id)
    ownership-record (is-eq user (get current-owner ownership-record))
    false
  )
)

;; Check if license is active
(define-read-only (is-license-active (license-id uint))
  (match (map-get? license-agreements license-id)
    license-record (and (get is-active license-record)
                        (< (unwrap-panic (get-stacks-block-info? time stacks-block-height)) 
                           (get end-time license-record)))
    false
  )
)

;; Get total transfers
(define-read-only (get-total-transfers)
  (var-get total-transfers)
)

;; Get total licenses
(define-read-only (get-total-licenses)
  (var-get total-licenses)
)

;; private functions

;; Validate license type
(define-private (is-valid-license-type (license-type uint))
  (or (is-eq license-type LICENSE_EXCLUSIVE)
      (or (is-eq license-type LICENSE_NON_EXCLUSIVE)
          (or (is-eq license-type LICENSE_COMMERCIAL)
              (is-eq license-type LICENSE_PERSONAL))))
)
