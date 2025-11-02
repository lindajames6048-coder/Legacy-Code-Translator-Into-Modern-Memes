;; vibes-driven-linter
;; Rejects code that 'doesn't pass the vibe check' with actionable fixes
;; A smart contract for evaluating code quality based on maintainability and vibes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-score (err u202))
(define-constant err-already-reviewed (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-threshold (err u205))

;; Vibe check thresholds
(define-constant vibe-excellent u90)
(define-constant vibe-good u70)
(define-constant vibe-acceptable u50)
(define-constant vibe-poor u30)

;; Data Variables
(define-data-var review-counter uint u0)
(define-data-var minimum-vibe-score uint u50)
(define-data-var review-fee uint u500000) ;; 0.5 STX in microstacks

;; Data Maps
(define-map code-reviews
  { review-id: uint }
  {
    submitter: principal,
    code-hash: (buff 32),
    vibe-score: uint,
    maintainability-score: uint,
    readability-score: uint,
    timestamp: uint,
    reviewer: (optional principal),
    status: (string-ascii 20),
    fix-count: uint
  }
)

(define-map vibe-fixes
  { review-id: uint, fix-index: uint }
  {
    issue-description: (string-ascii 256),
    fix-suggestion: (string-ascii 256),
    severity: uint
  }
)

(define-map reviewer-stats
  { reviewer: principal }
  {
    total-reviews: uint,
    average-score: uint,
    reputation: uint
  }
)

(define-map submitter-history
  { submitter: principal }
  {
    total-submissions: uint,
    passed-reviews: uint,
    average-vibe-score: uint
  }
)

(define-map consensus-votes
  { review-id: uint, voter: principal }
  { agrees: bool, weight: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (calculate-overall-vibe (maintainability uint) (readability uint))
  (/ (+ maintainability readability) u2)
)

(define-private (get-vibe-rating (score uint))
  (if (>= score vibe-excellent)
    "excellent"
    (if (>= score vibe-good)
      "good"
      (if (>= score vibe-acceptable)
        "acceptable"
        (if (>= score vibe-poor)
          "poor"
          "critical"
        )
      )
    )
  )
)

;; Read-only Functions
(define-read-only (get-review (review-id uint))
  (map-get? code-reviews { review-id: review-id })
)

(define-read-only (get-fix (review-id uint) (fix-index uint))
  (map-get? vibe-fixes { review-id: review-id, fix-index: fix-index })
)

(define-read-only (get-reviewer-stats (reviewer principal))
  (default-to
    { total-reviews: u0, average-score: u0, reputation: u0 }
    (map-get? reviewer-stats { reviewer: reviewer })
  )
)

(define-read-only (get-submitter-history (submitter principal))
  (default-to
    { total-submissions: u0, passed-reviews: u0, average-vibe-score: u0 }
    (map-get? submitter-history { submitter: submitter })
  )
)

(define-read-only (get-review-count)
  (var-get review-counter)
)

(define-read-only (get-minimum-vibe-score)
  (var-get minimum-vibe-score)
)

(define-read-only (get-review-fee)
  (var-get review-fee)
)

(define-read-only (passes-vibe-check (review-id uint))
  (let
    (
      (review (unwrap! (get-review review-id) (err err-not-found)))
      (vibe-score (get vibe-score review))
    )
    (ok (>= vibe-score (var-get minimum-vibe-score)))
  )
)

(define-read-only (get-consensus-vote (review-id uint) (voter principal))
  (map-get? consensus-votes { review-id: review-id, voter: voter })
)

;; Public Functions
(define-public (submit-for-review (code-hash (buff 32)))
  (let
    (
      (review-id (+ (var-get review-counter) u1))
      (submitter-data (get-submitter-history tx-sender))
    )
    (try! (stx-transfer? (var-get review-fee) tx-sender contract-owner))
    
    (map-set code-reviews
      { review-id: review-id }
      {
        submitter: tx-sender,
        code-hash: code-hash,
        vibe-score: u0,
        maintainability-score: u0,
        readability-score: u0,
        timestamp: stacks-block-height,
        reviewer: none,
        status: "pending",
        fix-count: u0
      }
    )
    
    (map-set submitter-history
      { submitter: tx-sender }
      {
        total-submissions: (+ (get total-submissions submitter-data) u1),
        passed-reviews: (get passed-reviews submitter-data),
        average-vibe-score: (get average-vibe-score submitter-data)
      }
    )
    
    (var-set review-counter review-id)
    (ok review-id)
  )
)

(define-public (perform-review 
  (review-id uint)
  (maintainability-score uint)
  (readability-score uint)
)
  (let
    (
      (review (unwrap! (get-review review-id) err-not-found))
      (vibe-score (calculate-overall-vibe maintainability-score readability-score))
      (reviewer-data (get-reviewer-stats tx-sender))
    )
    (asserts! (<= maintainability-score u100) err-invalid-score)
    (asserts! (<= readability-score u100) err-invalid-score)
    (asserts! (is-eq (get status review) "pending") err-already-reviewed)
    
    (map-set code-reviews
      { review-id: review-id }
      (merge review {
        vibe-score: vibe-score,
        maintainability-score: maintainability-score,
        readability-score: readability-score,
        reviewer: (some tx-sender),
        status: "reviewed"
      })
    )
    
    (map-set reviewer-stats
      { reviewer: tx-sender }
      {
        total-reviews: (+ (get total-reviews reviewer-data) u1),
        average-score: (/ (+ (* (get average-score reviewer-data) (get total-reviews reviewer-data)) vibe-score) 
                          (+ (get total-reviews reviewer-data) u1)),
        reputation: (+ (get reputation reviewer-data) u1)
      }
    )
    
    (ok vibe-score)
  )
)

(define-public (add-fix-suggestion
  (review-id uint)
  (issue-description (string-ascii 256))
  (fix-suggestion (string-ascii 256))
  (severity uint)
)
  (let
    (
      (review (unwrap! (get-review review-id) err-not-found))
      (fix-index (get fix-count review))
    )
    (asserts! (is-some (get reviewer review)) err-unauthorized)
    (asserts! (is-eq (unwrap-panic (get reviewer review)) tx-sender) err-unauthorized)
    (asserts! (<= severity u10) err-invalid-score)
    
    (map-set vibe-fixes
      { review-id: review-id, fix-index: fix-index }
      {
        issue-description: issue-description,
        fix-suggestion: fix-suggestion,
        severity: severity
      }
    )
    
    (map-set code-reviews
      { review-id: review-id }
      (merge review { fix-count: (+ fix-index u1) })
    )
    
    (ok fix-index)
  )
)

(define-public (vote-on-review (review-id uint) (agrees bool) (weight uint))
  (let
    (
      (review (unwrap! (get-review review-id) err-not-found))
      (existing-vote (get-consensus-vote review-id tx-sender))
    )
    (asserts! (is-none existing-vote) err-already-reviewed)
    (asserts! (is-eq (get status review) "reviewed") err-invalid-score)
    (asserts! (<= weight u10) err-invalid-score)
    
    (map-set consensus-votes
      { review-id: review-id, voter: tx-sender }
      { agrees: agrees, weight: weight }
    )
    
    (ok true)
  )
)

(define-public (finalize-review (review-id uint))
  (let
    (
      (review (unwrap! (get-review review-id) err-not-found))
      (passes (>= (get vibe-score review) (var-get minimum-vibe-score)))
      (submitter (get submitter review))
      (submitter-data (get-submitter-history submitter))
      (total-subs (get total-submissions submitter-data))
      (passed-subs (get passed-reviews submitter-data))
      (avg-score (get average-vibe-score submitter-data))
    )
    (asserts! (is-eq (get status review) "reviewed") err-already-reviewed)
    
    (map-set code-reviews
      { review-id: review-id }
      (merge review { status: (if passes "passed" "failed") })
    )
    
    (map-set submitter-history
      { submitter: submitter }
      {
        total-submissions: total-subs,
        passed-reviews: (if passes (+ passed-subs u1) passed-subs),
        average-vibe-score: (/ (+ (* avg-score total-subs) (get vibe-score review)) (+ total-subs u1))
      }
    )
    
    (ok passes)
  )
)

(define-public (set-minimum-vibe-score (new-threshold uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= new-threshold u100) err-invalid-threshold)
    (var-set minimum-vibe-score new-threshold)
    (ok true)
  )
)

(define-public (set-review-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set review-fee new-fee)
    (ok true)
  )
)

;; title: vibes-driven-linter
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

