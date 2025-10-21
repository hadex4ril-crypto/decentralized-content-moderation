;; title: content-review
;; version: 1.0.0
;; summary: Distributed content review and moderation system
;; description: Manages content submission, review workflows, moderator assignments, and appeals processing

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-content-not-found (err u101))
(define-constant err-already-reviewed (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-not-moderator (err u104))
(define-constant err-appeal-not-found (err u105))
(define-constant err-moderator-exists (err u106))
(define-constant err-invalid-score (err u107))

(define-constant status-pending u0)
(define-constant status-approved u1)
(define-constant status-rejected u2)
(define-constant status-flagged u3)
(define-constant status-under-appeal u4)

;; data vars
(define-data-var content-nonce uint u0)
(define-data-var review-nonce uint u0)
(define-data-var appeal-nonce uint u0)
(define-data-var moderator-count uint u0)
(define-data-var total-reviews uint u0)

;; data maps
(define-map moderators principal {
  reputation-score: uint,
  total-reviews: uint,
  accurate-reviews: uint,
  joined-at: uint,
  is-active: bool
})

(define-map content {
  content-id: uint
} {
  creator: principal,
  content-hash: (string-ascii 64),
  submitted-at: uint,
  status: uint,
  review-count: uint,
  flag-count: uint
})

(define-map reviews {
  review-id: uint
} {
  content-id: uint,
  moderator: principal,
  decision: uint,
  bias-detected: bool,
  harmful-content: bool,
  cultural-sensitivity-score: uint,
  reviewed-at: uint,
  notes: (string-utf8 256)
})

(define-map appeals {
  appeal-id: uint
} {
  content-id: uint,
  appellant: principal,
  reason: (string-utf8 512),
  status: uint,
  filed-at: uint,
  resolved-at: (optional uint),
  committee-decision: (optional uint)
})

(define-map content-flags {
  content-id: uint,
  flagger: principal
} {
  reason: (string-utf8 256),
  flagged-at: uint,
  severity: uint
})

;; public functions

(define-public (register-moderator)
  (let ((caller tx-sender))
    (asserts! (is-none (map-get? moderators caller)) err-moderator-exists)
    (map-set moderators caller {
      reputation-score: u100,
      total-reviews: u0,
      accurate-reviews: u0,
      joined-at: stacks-block-height,
      is-active: true
    })
    (var-set moderator-count (+ (var-get moderator-count) u1))
    (ok true)
  )
)

(define-public (submit-content (content-hash (string-ascii 64)))
  (let (
    (content-id (var-get content-nonce))
  )
    (map-set content { content-id: content-id } {
      creator: tx-sender,
      content-hash: content-hash,
      submitted-at: stacks-block-height,
      status: status-pending,
      review-count: u0,
      flag-count: u0
    })
    (var-set content-nonce (+ content-id u1))
    (ok content-id)
  )
)

(define-public (review-content (
  content-id uint)
  (decision uint)
  (bias-detected bool)
  (harmful-content bool)
  (cultural-sensitivity-score uint)
  (notes (string-utf8 256))
)
  (let (
    (moderator-info (unwrap! (map-get? moderators tx-sender) err-not-moderator))
    (content-data (unwrap! (map-get? content { content-id: content-id }) err-content-not-found))
    (review-id (var-get review-nonce))
  )
    (asserts! (get is-active moderator-info) err-not-authorized)
    (asserts! (or (is-eq decision status-approved) (is-eq decision status-rejected) (is-eq decision status-flagged)) err-invalid-status)
    (asserts! (<= cultural-sensitivity-score u100) err-invalid-score)
    
    (map-set reviews { review-id: review-id } {
      content-id: content-id,
      moderator: tx-sender,
      decision: decision,
      bias-detected: bias-detected,
      harmful-content: harmful-content,
      cultural-sensitivity-score: cultural-sensitivity-score,
      reviewed-at: stacks-block-height,
      notes: notes
    })
    
    (map-set content { content-id: content-id } (merge content-data {
      status: decision,
      review-count: (+ (get review-count content-data) u1)
    }))
    
    (map-set moderators tx-sender (merge moderator-info {
      total-reviews: (+ (get total-reviews moderator-info) u1)
    }))
    
    (var-set review-nonce (+ review-id u1))
    (var-set total-reviews (+ (var-get total-reviews) u1))
    (ok review-id)
  )
)

(define-public (flag-content (content-id uint) (reason (string-utf8 256)) (severity uint))
  (let (
    (content-data (unwrap! (map-get? content { content-id: content-id }) err-content-not-found))
  )
    (map-set content-flags { content-id: content-id, flagger: tx-sender } {
      reason: reason,
      flagged-at: stacks-block-height,
      severity: severity
    })
    
    (map-set content { content-id: content-id } (merge content-data {
      flag-count: (+ (get flag-count content-data) u1),
      status: status-flagged
    }))
    (ok true)
  )
)

(define-public (file-appeal (content-id uint) (reason (string-utf8 512)))
  (let (
    (content-data (unwrap! (map-get? content { content-id: content-id }) err-content-not-found))
    (appeal-id (var-get appeal-nonce))
  )
    (asserts! (is-eq (get creator content-data) tx-sender) err-not-authorized)
    
    (map-set appeals { appeal-id: appeal-id } {
      content-id: content-id,
      appellant: tx-sender,
      reason: reason,
      status: status-pending,
      filed-at: stacks-block-height,
      resolved-at: none,
      committee-decision: none
    })
    
    (map-set content { content-id: content-id } (merge content-data {
      status: status-under-appeal
    }))
    
    (var-set appeal-nonce (+ appeal-id u1))
    (ok appeal-id)
  )
)

(define-public (resolve-appeal (appeal-id uint) (decision uint))
  (let (
    (appeal-data (unwrap! (map-get? appeals { appeal-id: appeal-id }) err-appeal-not-found))
    (moderator-info (unwrap! (map-get? moderators tx-sender) err-not-moderator))
  )
    (asserts! (get is-active moderator-info) err-not-authorized)
    (asserts! (or (is-eq decision status-approved) (is-eq decision status-rejected)) err-invalid-status)
    
    (map-set appeals { appeal-id: appeal-id } (merge appeal-data {
      status: decision,
      resolved-at: (some stacks-block-height),
      committee-decision: (some decision)
    }))
    (ok true)
  )
)

(define-public (update-moderator-reputation (moderator principal) (accurate bool))
  (let (
    (moderator-info (unwrap! (map-get? moderators moderator) err-not-moderator))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set moderators moderator (merge moderator-info {
      accurate-reviews: (if accurate (+ (get accurate-reviews moderator-info) u1) (get accurate-reviews moderator-info)),
      reputation-score: (if accurate 
        (+ (get reputation-score moderator-info) u5)
        (if (> (get reputation-score moderator-info) u5)
          (- (get reputation-score moderator-info) u5)
          u0
        )
      )
    }))
    (ok true)
  )
)

(define-public (deactivate-moderator (moderator principal))
  (let (
    (moderator-info (unwrap! (map-get? moderators moderator) err-not-moderator))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set moderators moderator (merge moderator-info {
      is-active: false
    }))
    (ok true)
  )
)

;; read only functions

(define-read-only (get-content-info (content-id uint))
  (ok (map-get? content { content-id: content-id }))
)

(define-read-only (get-review-info (review-id uint))
  (ok (map-get? reviews { review-id: review-id }))
)

(define-read-only (get-appeal-info (appeal-id uint))
  (ok (map-get? appeals { appeal-id: appeal-id }))
)

(define-read-only (get-moderator-info (moderator principal))
  (ok (map-get? moderators moderator))
)

(define-read-only (get-content-flag (content-id uint) (flagger principal))
  (ok (map-get? content-flags { content-id: content-id, flagger: flagger }))
)

(define-read-only (get-total-content)
  (ok (var-get content-nonce))
)

(define-read-only (get-total-reviews)
  (ok (var-get total-reviews))
)

(define-read-only (get-total-moderators)
  (ok (var-get moderator-count))
)

(define-read-only (is-moderator (address principal))
  (ok (is-some (map-get? moderators address)))
)

