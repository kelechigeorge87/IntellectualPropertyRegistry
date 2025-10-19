;; title: infringement-detector
;; version: 1.0.0
;; summary: Helps identify potential IP infringement through pattern matching
;; description: Compares submissions against existing IP records and manages infringement reports

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_NOT_FOUND (err u301))
(define-constant ERR_INVALID_PARAMS (err u302))
(define-constant ERR_REPORT_EXISTS (err u303))
(define-constant ERR_INVALID_STATUS (err u304))

;; Similarity thresholds (basis points)
(define-constant SIMILARITY_THRESHOLD_HIGH u8000) ;; 80%
(define-constant SIMILARITY_THRESHOLD_MEDIUM u6000) ;; 60%
(define-constant SIMILARITY_THRESHOLD_LOW u4000) ;; 40%

;; Report statuses
(define-constant STATUS_PENDING u1)
(define-constant STATUS_INVESTIGATING u2)
(define-constant STATUS_CONFIRMED u3)
(define-constant STATUS_DISMISSED u4)
(define-constant STATUS_RESOLVED u5)

;; data vars
(define-data-var next-report-id uint u1)
(define-data-var next-comparison-id uint u1)
(define-data-var total-reports uint u0)
(define-data-var total-comparisons uint u0)

;; data maps
(define-map infringement-reports
  uint ;; Report ID
  {
    ip-id: uint,
    reporter: principal,
    alleged-infringer: principal,
    infringing-content: (string-ascii 1024),
    content-hash: (buff 32),
    similarity-score: uint,
    report-time: uint,
    report-block: uint,
    status: uint,
    investigation-notes: (string-ascii 2048),
    resolution-notes: (string-ascii 1024)
  }
)

(define-map similarity-comparisons
  uint ;; Comparison ID
  {
    content-hash-1: (buff 32),
    content-hash-2: (buff 32),
    similarity-score: uint,
    comparison-time: uint,
    requester: principal,
    comparison-method: uint ;; 1=hash, 2=content, 3=metadata
  }
)

(define-map ip-reports
  uint ;; IP ID
  (list 50 uint) ;; List of report IDs
)

(define-map reporter-reports
  principal ;; Reporter address
  (list 20 uint) ;; List of report IDs
)

(define-map content-similarity-cache
  (buff 32) ;; Content hash
  (list 10 { ip-id: uint, similarity: uint }) ;; Similar IPs with scores
)

(define-map infringement-evidence
  uint ;; Report ID
  (list 10 (string-ascii 512)) ;; Evidence strings
)

;; public functions

;; Check content similarity against existing IPs
(define-public (check-similarity (content (string-ascii 1024)) (target-ip-id uint))
  (let (
    (content-hash (keccak256 (unwrap-panic (to-consensus-buff? content))))
    (comparison-id (var-get next-comparison-id))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
  )
    ;; Calculate similarity (simplified - in real implementation would use more sophisticated algorithms)
    (let ((similarity-score (calculate-content-similarity content-hash target-ip-id)))
      
      ;; Record comparison
      (map-set similarity-comparisons comparison-id {
        content-hash-1: content-hash,
        content-hash-2: 0x00, ;; Simplified - would be target IP hash
        similarity-score: similarity-score,
        comparison-time: current-time,
        requester: tx-sender,
        comparison-method: u2
      })
      
      ;; Update cache if high similarity
      (if (>= similarity-score SIMILARITY_THRESHOLD_MEDIUM)
        (let ((current-cache (default-to (list) (map-get? content-similarity-cache content-hash))))
          (map-set content-similarity-cache content-hash 
            (unwrap-panic (as-max-len? (append current-cache { ip-id: target-ip-id, similarity: similarity-score }) u10)))
        )
        true
      )
      
      ;; Update counters
      (var-set next-comparison-id (+ comparison-id u1))
      (var-set total-comparisons (+ (var-get total-comparisons) u1))
      
      (print {
        event: "similarity-checked",
        comparison-id: comparison-id,
        target-ip-id: target-ip-id,
        similarity-score: similarity-score,
        high-similarity: (>= similarity-score SIMILARITY_THRESHOLD_HIGH)
      })
      
      (ok { comparison-id: comparison-id, similarity-score: similarity-score })
    )
  )
)

;; Report potential infringement
(define-public (report-infringement (ip-id uint) (alleged-infringer principal) (infringing-content (string-ascii 1024)) (evidence (list 5 (string-ascii 512))))
  (let (
    (report-id (var-get next-report-id))
    (content-hash (keccak256 (unwrap-panic (to-consensus-buff? infringing-content))))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
    (similarity-score (calculate-content-similarity content-hash ip-id))
  )
    ;; Validate inputs
    (asserts! (> (len infringing-content) u0) ERR_INVALID_PARAMS)
    (asserts! (not (is-eq tx-sender alleged-infringer)) ERR_INVALID_PARAMS)
    
    ;; Create infringement report
    (map-set infringement-reports report-id {
      ip-id: ip-id,
      reporter: tx-sender,
      alleged-infringer: alleged-infringer,
      infringing-content: infringing-content,
      content-hash: content-hash,
      similarity-score: similarity-score,
      report-time: current-time,
      report-block: stacks-block-height,
      status: STATUS_PENDING,
      investigation-notes: "",
      resolution-notes: ""
    })
    
    ;; Store evidence
    (map-set infringement-evidence report-id evidence)
    
    ;; Update IP reports list
    (let ((current-reports (default-to (list) (map-get? ip-reports ip-id))))
      (map-set ip-reports ip-id (unwrap-panic (as-max-len? (append current-reports report-id) u50)))
    )
    
    ;; Update reporter reports list
    (let ((reporter-report-list (default-to (list) (map-get? reporter-reports tx-sender))))
      (map-set reporter-reports tx-sender (unwrap-panic (as-max-len? (append reporter-report-list report-id) u20)))
    )
    
    ;; Update counters
    (var-set next-report-id (+ report-id u1))
    (var-set total-reports (+ (var-get total-reports) u1))
    
    (print {
      event: "infringement-reported",
      report-id: report-id,
      ip-id: ip-id,
      reporter: tx-sender,
      alleged-infringer: alleged-infringer,
      similarity-score: similarity-score
    })
    
    (ok report-id)
  )
)

;; Update infringement report status
(define-public (update-report-status (report-id uint) (new-status uint) (investigation-notes (string-ascii 2048)))
  (let ((report-record (unwrap! (map-get? infringement-reports report-id) ERR_NOT_FOUND)))
    ;; Only reporter or contract owner can update (in real implementation, would have moderator roles)
    (asserts! (or (is-eq tx-sender (get reporter report-record))
                  (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Validate status
    (asserts! (and (>= new-status STATUS_PENDING) (<= new-status STATUS_RESOLVED)) ERR_INVALID_STATUS)
    
    ;; Update report
    (map-set infringement-reports report-id (merge report-record {
      status: new-status,
      investigation-notes: investigation-notes
    }))
    
    (print {
      event: "report-status-updated",
      report-id: report-id,
      new-status: new-status,
      updater: tx-sender
    })
    
    (ok true)
  )
)

;; Resolve infringement report
(define-public (resolve-report (report-id uint) (resolution-notes (string-ascii 1024)))
  (let ((report-record (unwrap! (map-get? infringement-reports report-id) ERR_NOT_FOUND)))
    ;; Only contract owner can resolve (in real implementation, would have moderator roles)
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; Update report
    (map-set infringement-reports report-id (merge report-record {
      status: STATUS_RESOLVED,
      resolution-notes: resolution-notes
    }))
    
    (print {
      event: "report-resolved",
      report-id: report-id,
      resolver: tx-sender
    })
    
    (ok true)
  )
)

;; Batch similarity check against multiple IPs
(define-public (batch-similarity-check (content (string-ascii 1024)) (ip-ids (list 10 uint)))
  (let (
    (content-hash (keccak256 (unwrap-panic (to-consensus-buff? content))))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
  )
    ;; Process each IP ID (simplified implementation)
    (let ((results (map batch-check-single ip-ids)))
      
      (print {
        event: "batch-similarity-check",
        content-hash: content-hash,
        ip-count: (len ip-ids),
        requester: tx-sender
      })
      
      (ok results)
    )
  )
)

;; read only functions

;; Get infringement report
(define-read-only (get-infringement-report (report-id uint))
  (map-get? infringement-reports report-id)
)

;; Get comparison record
(define-read-only (get-comparison-record (comparison-id uint))
  (map-get? similarity-comparisons comparison-id)
)

;; Get IP reports
(define-read-only (get-ip-reports (ip-id uint))
  (default-to (list) (map-get? ip-reports ip-id))
)

;; Get reporter's reports
(define-read-only (get-reporter-reports (reporter principal))
  (default-to (list) (map-get? reporter-reports reporter))
)

;; Get report evidence
(define-read-only (get-report-evidence (report-id uint))
  (default-to (list) (map-get? infringement-evidence report-id))
)

;; Get similarity cache
(define-read-only (get-similarity-cache (content-hash (buff 32)))
  (default-to (list) (map-get? content-similarity-cache content-hash))
)

;; Check if report exists
(define-read-only (report-exists (report-id uint))
  (is-some (map-get? infringement-reports report-id))
)

;; Get total reports
(define-read-only (get-total-reports)
  (var-get total-reports)
)

;; Get total comparisons
(define-read-only (get-total-comparisons)
  (var-get total-comparisons)
)

;; Get reports by status
(define-read-only (get-reports-by-status (status uint))
  ;; Simplified - in real implementation would maintain status indexes
  (ok status)
)

;; Get similarity threshold info
(define-read-only (get-similarity-thresholds)
  {
    high: SIMILARITY_THRESHOLD_HIGH,
    medium: SIMILARITY_THRESHOLD_MEDIUM,
    low: SIMILARITY_THRESHOLD_LOW
  }
)

;; private functions

;; Calculate content similarity (simplified algorithm)
(define-private (calculate-content-similarity (content-hash (buff 32)) (target-ip-id uint))
  ;; Simplified similarity calculation
  ;; In real implementation would use sophisticated algorithms like:
  ;; - Hamming distance for hashes
  ;; - Levenshtein distance for text
  ;; - Jaccard similarity for sets
  ;; - Cosine similarity for vectors
  (let ((hash-diff (len content-hash))) ;; Placeholder calculation
    (if (> hash-diff u16)
      u3000 ;; 30% similarity
      u7000 ;; 70% similarity
    )
  )
)

;; Batch check single IP (helper for batch operations)
(define-private (batch-check-single (ip-id uint))
  {
    ip-id: ip-id,
    similarity: u5000 ;; Placeholder - would calculate actual similarity
  }
)

;; Validate report status
(define-private (is-valid-status (status uint))
  (and (>= status STATUS_PENDING) (<= status STATUS_RESOLVED))
)

;; Calculate hash similarity score
(define-private (hash-similarity-score (hash1 (buff 32)) (hash2 (buff 32)))
  ;; Simplified hash comparison
  ;; In real implementation would use proper hash distance algorithms
  (if (is-eq hash1 hash2)
    u10000 ;; 100% match
    u1000  ;; 10% match (placeholder)
  )
)
