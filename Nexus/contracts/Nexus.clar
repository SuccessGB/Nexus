;; Nexus - Community-Driven Governance Platform
;; A Bitcoin-secured platform for decentralized decision making and community engagement

;; Constants
(define-constant PLATFORM_ADMIN tx-sender)
(define-constant ERR_UNAUTHORIZED_ACCESS (err u200))
(define-constant ERR_MOTION_NOT_FOUND (err u201))
(define-constant ERR_DUPLICATE_VOTE (err u202))
(define-constant ERR_BALLOT_CLOSED (err u203))
(define-constant ERR_INSUFFICIENT_INFLUENCE (err u204))
(define-constant ERR_INVALID_DURATION (err u205))

;; Data Variables
(define-data-var motion-counter uint u0)
(define-data-var minimum-influence-threshold uint u100)
(define-data-var ballot-duration uint u1008) ;; ~1 week in blocks

;; Data Maps
(define-map community-motions
  uint
  {
    subject: (string-ascii 100),
    details: (string-ascii 500),
    initiator: principal,
    launch-block: uint,
    closing-block: uint,
    support-votes: uint,
    opposition-votes: uint,
    finalized: bool,
    category: (string-ascii 20) ;; "policy", "community", "treasury"
  }
)

(define-map member-ballots
  {motion-id: uint, member: principal}
  {stance: bool, influence: uint}
)

(define-map member-influence
  principal
  uint
)

(define-map member-identity
  principal
  {
    handle: (string-ascii 50),
    description: (string-ascii 200),
    registration-block: uint,
    contribution-count: uint
  }
)

(define-map community-contributions
  uint
  {
    contributor: principal,
    message: (string-ascii 500),
    created-at: uint,
    endorsements: uint,
    linked-motion: (optional uint)
  }
)

(define-data-var contribution-counter uint u0)

;; Influence Management
(define-public (bootstrap-influence (amount uint))
  (begin
    (asserts! (is-eq tx-sender PLATFORM_ADMIN) ERR_UNAUTHORIZED_ACCESS)
    (map-set member-influence tx-sender amount)
    (ok true)
  )
)

(define-private (grant-influence (member principal) (amount uint))
  (let ((existing-influence (default-to u0 (map-get? member-influence member))))
    (map-set member-influence member (+ existing-influence amount))
    true
  )
)

(define-read-only (get-member-influence (member principal))
  (default-to u0 (map-get? member-influence member))
)

;; Member Identity Management
(define-public (register-identity (handle (string-ascii 50)) (description (string-ascii 200)))
  (let ((registration-block stacks-block-height))
    (begin
      (map-set member-identity tx-sender {
        handle: handle,
        description: description,
        registration-block: registration-block,
        contribution-count: u0
      })
      (map-set member-influence tx-sender u10) ;; Initial influence
      (ok true)
    )
  )
)

(define-read-only (get-member-identity (member principal))
  (map-get? member-identity member)
)

;; Motion System
(define-public (initiate-motion 
  (subject (string-ascii 100)) 
  (details (string-ascii 500))
  (category (string-ascii 20)))
  (let (
    (motion-id (+ (var-get motion-counter) u1))
    (initiator-influence (get-member-influence tx-sender))
    (launch-block stacks-block-height)
    (closing-block (+ stacks-block-height (var-get ballot-duration)))
  )
    (asserts! (>= initiator-influence (var-get minimum-influence-threshold)) ERR_INSUFFICIENT_INFLUENCE)
    (map-set community-motions motion-id {
      subject: subject,
      details: details,
      initiator: tx-sender,
      launch-block: launch-block,
      closing-block: closing-block,
      support-votes: u0,
      opposition-votes: u0,
      finalized: false,
      category: category
    })
    (var-set motion-counter motion-id)
    (ok motion-id)
  )
)

(define-public (cast-ballot (motion-id uint) (stance bool))
  (let (
    (motion (unwrap! (map-get? community-motions motion-id) ERR_MOTION_NOT_FOUND))
    (voter-influence (get-member-influence tx-sender))
    (current-block stacks-block-height)
  )
    (asserts! (<= current-block (get closing-block motion)) ERR_BALLOT_CLOSED)
    (asserts! (is-none (map-get? member-ballots {motion-id: motion-id, member: tx-sender})) ERR_DUPLICATE_VOTE)
    
    ;; Record the ballot
    (map-set member-ballots {motion-id: motion-id, member: tx-sender} {stance: stance, influence: voter-influence})
    
    ;; Update motion vote tallies
    (map-set community-motions motion-id 
      (if stance
        (merge motion {support-votes: (+ (get support-votes motion) voter-influence)})
        (merge motion {opposition-votes: (+ (get opposition-votes motion) voter-influence)})
      )
    )
    
    ;; Grant participation influence
    (grant-influence tx-sender u1)
    (ok true)
  )
)

;; Community Features
(define-public (publish-contribution (message (string-ascii 500)) (linked-motion (optional uint)))
  (let (
    (contribution-id (+ (var-get contribution-counter) u1))
    (member-profile (unwrap! (get-member-identity tx-sender) (err u206)))
  )
    (map-set community-contributions contribution-id {
      contributor: tx-sender,
      message: message,
      created-at: stacks-block-height,
      endorsements: u0,
      linked-motion: linked-motion
    })
    
    ;; Update member's contribution count
    (map-set member-identity tx-sender (merge member-profile {contribution-count: (+ (get contribution-count member-profile) u1)}))
    
    (var-set contribution-counter contribution-id)
    (grant-influence tx-sender u2) ;; Grant influence for contributing
    (ok contribution-id)
  )
)

(define-public (endorse-contribution (contribution-id uint))
  (let ((contribution (unwrap! (map-get? community-contributions contribution-id) (err u207))))
    (map-set community-contributions contribution-id (merge contribution {endorsements: (+ (get endorsements contribution) u1)}))
    (grant-influence (get contributor contribution) u1) ;; Grant influence to contributor
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-motion (motion-id uint))
  (map-get? community-motions motion-id)
)

(define-read-only (get-ballot (motion-id uint) (member principal))
  (map-get? member-ballots {motion-id: motion-id, member: member})
)

(define-read-only (get-contribution (contribution-id uint))
  (map-get? community-contributions contribution-id)
)

(define-read-only (get-motion-count)
  (var-get motion-counter)
)

(define-read-only (get-contribution-count)
  (var-get contribution-counter)
)

;; Administrative functions
(define-public (update-influence-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender PLATFORM_ADMIN) ERR_UNAUTHORIZED_ACCESS)
    (ok (var-set minimum-influence-threshold new-threshold))
  )
)

(define-public (update-ballot-duration (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender PLATFORM_ADMIN) ERR_UNAUTHORIZED_ACCESS)
    (asserts! (> new-duration u0) ERR_INVALID_DURATION)
    (ok (var-set ballot-duration new-duration))
  )
)