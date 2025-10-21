;; title: governance-transparency
;; version: 1.0.0
;; summary: Governance and transparency for content moderation system
;; description: Manages policy proposals, moderator selection, reputation systems, and public audit logs

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u200))
(define-constant err-proposal-not-found (err u201))
(define-constant err-already-voted (err u202))
(define-constant err-voting-closed (err u203))
(define-constant err-invalid-proposal (err u204))
(define-constant err-moderator-not-found (err u205))
(define-constant err-report-not-found (err u206))
(define-constant err-invalid-vote (err u207))

(define-constant proposal-status-active u0)
(define-constant proposal-status-passed u1)
(define-constant proposal-status-rejected u2)
(define-constant proposal-status-executed u3)

(define-constant vote-yes u1)
(define-constant vote-no u2)
(define-constant vote-abstain u3)

;; data vars
(define-data-var proposal-nonce uint u0)
(define-data-var report-nonce uint u0)
(define-data-var total-moderator-applications uint u0)
(define-data-var min-votes-required uint u10)
(define-data-var voting-period uint u1440) ;; blocks (~10 days)

;; data maps
(define-map policy-proposals {
  proposal-id: uint
} {
  proposer: principal,
  title: (string-utf8 128),
  description: (string-utf8 1024),
  proposed-at: uint,
  voting-ends-at: uint,
  status: uint,
  yes-votes: uint,
  no-votes: uint,
  abstain-votes: uint,
  executed-at: (optional uint)
})

(define-map proposal-votes {
  proposal-id: uint,
  voter: principal
} {
  vote: uint,
  voted-at: uint,
  voting-power: uint
})

(define-map moderator-applications {
  applicant: principal
} {
  applied-at: uint,
  status: uint,
  endorsements: uint,
  background: (string-utf8 512),
  approved-by: (optional principal),
  reviewed-at: (optional uint)
})

(define-map moderator-stats {
  moderator: principal
} {
  reputation-score: uint,
  total-decisions: uint,
  accurate-decisions: uint,
  overturned-decisions: uint,
  appeals-handled: uint,
  community-rating: uint,
  last-active: uint
})

(define-map enforcement-reports {
  report-id: uint
} {
  report-period-start: uint,
  report-period-end: uint,
  total-content-reviewed: uint,
  total-approvals: uint,
  total-rejections: uint,
  total-flags: uint,
  total-appeals: uint,
  appeals-overturned: uint,
  active-moderators: uint,
  created-at: uint
})

(define-map audit-logs {
  log-id: uint
} {
  action-type: (string-ascii 32),
  actor: principal,
  target: (optional principal),
  content-id: (optional uint),
  timestamp: uint,
  details: (string-utf8 256)
})

(define-map community-guidelines {
  guideline-id: uint
} {
  title: (string-utf8 128),
  description: (string-utf8 512),
  category: (string-ascii 32),
  effective-from: uint,
  updated-by: principal,
  version: uint
})

;; public functions

(define-public (submit-policy-proposal (
  title (string-utf8 128))
  (description (string-utf8 1024))
)
  (let (
    (proposal-id (var-get proposal-nonce))
    (voting-ends (+ stacks-block-height (var-get voting-period)))
  )
    (map-set policy-proposals { proposal-id: proposal-id } {
      proposer: tx-sender,
      title: title,
      description: description,
      proposed-at: stacks-block-height,
      voting-ends-at: voting-ends,
      status: proposal-status-active,
      yes-votes: u0,
      no-votes: u0,
      abstain-votes: u0,
      executed-at: none
    })
    (var-set proposal-nonce (+ proposal-id u1))
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote uint))
  (let (
    (proposal (unwrap! (map-get? policy-proposals { proposal-id: proposal-id }) err-proposal-not-found))
  )
    (asserts! (<= stacks-block-height (get voting-ends-at proposal)) err-voting-closed)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender })) err-already-voted)
    (asserts! (or (is-eq vote vote-yes) (is-eq vote vote-no) (is-eq vote vote-abstain)) err-invalid-vote)
    
    (map-set proposal-votes { proposal-id: proposal-id, voter: tx-sender } {
      vote: vote,
      voted-at: stacks-block-height,
      voting-power: u1
    })
    
    (map-set policy-proposals { proposal-id: proposal-id } (merge proposal {
      yes-votes: (if (is-eq vote vote-yes) (+ (get yes-votes proposal) u1) (get yes-votes proposal)),
      no-votes: (if (is-eq vote vote-no) (+ (get no-votes proposal) u1) (get no-votes proposal)),
      abstain-votes: (if (is-eq vote vote-abstain) (+ (get abstain-votes proposal) u1) (get abstain-votes proposal))
    }))
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? policy-proposals { proposal-id: proposal-id }) err-proposal-not-found))
    (total-votes (+ (+ (get yes-votes proposal) (get no-votes proposal)) (get abstain-votes proposal)))
  )
    (asserts! (> stacks-block-height (get voting-ends-at proposal)) err-voting-closed)
    (asserts! (is-eq (get status proposal) proposal-status-active) err-invalid-proposal)
    (asserts! (>= total-votes (var-get min-votes-required)) err-invalid-proposal)
    
    (map-set policy-proposals { proposal-id: proposal-id } (merge proposal {
      status: (if (> (get yes-votes proposal) (get no-votes proposal)) proposal-status-passed proposal-status-rejected)
    }))
    (ok true)
  )
)

(define-public (apply-as-moderator (background (string-utf8 512)))
  (begin
    (asserts! (is-none (map-get? moderator-applications { applicant: tx-sender })) err-already-voted)
    
    (map-set moderator-applications { applicant: tx-sender } {
      applied-at: stacks-block-height,
      status: u0,
      endorsements: u0,
      background: background,
      approved-by: none,
      reviewed-at: none
    })
    (var-set total-moderator-applications (+ (var-get total-moderator-applications) u1))
    (ok true)
  )
)

(define-public (approve-moderator-application (applicant principal))
  (let (
    (application (unwrap! (map-get? moderator-applications { applicant: applicant }) err-moderator-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set moderator-applications { applicant: applicant } (merge application {
      status: u1,
      approved-by: (some tx-sender),
      reviewed-at: (some stacks-block-height)
    }))
    
    (map-set moderator-stats { moderator: applicant } {
      reputation-score: u100,
      total-decisions: u0,
      accurate-decisions: u0,
      overturned-decisions: u0,
      appeals-handled: u0,
      community-rating: u50,
      last-active: stacks-block-height
    })
    (ok true)
  )
)

(define-public (update-moderator-stats (
  moderator principal)
  (decisions-delta uint)
  (accurate-delta uint)
  (overturned-delta uint)
  (appeals-delta uint)
)
  (let (
    (stats (unwrap! (map-get? moderator-stats { moderator: moderator }) err-moderator-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set moderator-stats { moderator: moderator } (merge stats {
      total-decisions: (+ (get total-decisions stats) decisions-delta),
      accurate-decisions: (+ (get accurate-decisions stats) accurate-delta),
      overturned-decisions: (+ (get overturned-decisions stats) overturned-delta),
      appeals-handled: (+ (get appeals-handled stats) appeals-delta),
      last-active: stacks-block-height
    }))
    (ok true)
  )
)

(define-public (publish-enforcement-report (
  period-start uint)
  (period-end uint)
  (content-reviewed uint)
  (approvals uint)
  (rejections uint)
  (flags uint)
  (appeals uint)
  (appeals-overturned uint)
  (active-moderators uint)
)
  (let (
    (report-id (var-get report-nonce))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set enforcement-reports { report-id: report-id } {
      report-period-start: period-start,
      report-period-end: period-end,
      total-content-reviewed: content-reviewed,
      total-approvals: approvals,
      total-rejections: rejections,
      total-flags: flags,
      total-appeals: appeals,
      appeals-overturned: appeals-overturned,
      active-moderators: active-moderators,
      created-at: stacks-block-height
    })
    (var-set report-nonce (+ report-id u1))
    (ok report-id)
  )
)

(define-public (create-audit-log (
  log-id uint)
  (action-type (string-ascii 32))
  (target (optional principal))
  (content-id (optional uint))
  (details (string-utf8 256))
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set audit-logs { log-id: log-id } {
      action-type: action-type,
      actor: tx-sender,
      target: target,
      content-id: content-id,
      timestamp: stacks-block-height,
      details: details
    })
    (ok true)
  )
)

(define-public (update-community-guideline (
  guideline-id uint)
  (title (string-utf8 128))
  (description (string-utf8 512))
  (category (string-ascii 32))
)
  (let (
    (existing (map-get? community-guidelines { guideline-id: guideline-id }))
  )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    
    (map-set community-guidelines { guideline-id: guideline-id } {
      title: title,
      description: description,
      category: category,
      effective-from: stacks-block-height,
      updated-by: tx-sender,
      version: (match existing guide (+ (get version guide) u1) u1)
    })
    (ok true)
  )
)

;; read only functions

(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? policy-proposals { proposal-id: proposal-id }))
)

(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
  (ok (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-moderator-application (applicant principal))
  (ok (map-get? moderator-applications { applicant: applicant }))
)

(define-read-only (get-moderator-stats (moderator principal))
  (ok (map-get? moderator-stats { moderator: moderator }))
)

(define-read-only (get-enforcement-report (report-id uint))
  (ok (map-get? enforcement-reports { report-id: report-id }))
)

(define-read-only (get-audit-log (log-id uint))
  (ok (map-get? audit-logs { log-id: log-id }))
)

(define-read-only (get-community-guideline (guideline-id uint))
  (ok (map-get? community-guidelines { guideline-id: guideline-id }))
)

(define-read-only (get-total-proposals)
  (ok (var-get proposal-nonce))
)

(define-read-only (get-total-reports)
  (ok (var-get report-nonce))
)

(define-read-only (get-voting-parameters)
  (ok {
    min-votes: (var-get min-votes-required),
    voting-period: (var-get voting-period)
  })
)

