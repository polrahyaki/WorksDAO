;; WorksDAO - Blockchain Public Works DAO Contract
;; A decentralized autonomous organization for managing public infrastructure repairs

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INVALID-PARAMS (err u102))
(define-constant ERR-ALREADY-EXISTS (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-VOTING-CLOSED (err u105))
(define-constant ERR-VOTING-OPEN (err u106))
(define-constant ERR-ALREADY-VOTED (err u107))
(define-constant ERR-NOT-CONTRACTOR (err u108))
(define-constant ERR-PROJECT-NOT-ACTIVE (err u109))

;; Project Status Constants
(define-constant STATUS-PROPOSED u0)
(define-constant STATUS-VOTING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-REJECTED u5)

;; Project Priority Constants
(define-constant PRIORITY-EMERGENCY u0)
(define-constant PRIORITY-HIGH u1)
(define-constant PRIORITY-MEDIUM u2)
(define-constant PRIORITY-LOW u3)

;; Project Category Constants
(define-constant CATEGORY-ROADS u0)
(define-constant CATEGORY-BRIDGES u1)
(define-constant CATEGORY-WATER u2)
(define-constant CATEGORY-POWER u3)
(define-constant CATEGORY-OTHER u4)

;; Data Variables
(define-data-var project-counter uint u0)
(define-data-var contractor-counter uint u0)
(define-data-var total-treasury uint u0)
(define-data-var voting-period uint u1440) ;; blocks (approximately 10 days)
(define-data-var min-quorum uint u1000) ;; minimum votes needed
(define-data-var emergency-pause bool false)

;; Data Maps

;; Project structure
(define-map projects uint {
  id: uint,
  title: (string-ascii 100),
  description: (string-ascii 500),
  category: uint,
  priority: uint,
  estimated-cost: uint,
  actual-cost: uint,
  proposer: principal,
  contractor: (optional principal),
  status: uint,
  votes-for: uint,
  votes-against: uint,
  voting-ends: uint,
  created-at: uint,
  milestones-completed: uint,
  total-milestones: uint
})

;; Contractor structure
(define-map contractors principal {
  id: uint,
  name: (string-ascii 100),
  reputation-score: uint,
  projects-completed: uint,
  total-earned: uint,
  is-verified: bool,
  registration-date: uint
})

;; Voting records
(define-map votes {project-id: uint, voter: principal} {
  vote: bool, ;; true for yes, false for no
  voting-power: uint,
  timestamp: uint
})

;; Project bids from contractors
(define-map project-bids {project-id: uint, contractor: principal} {
  bid-amount: uint,
  timeline-days: uint,
  description: (string-ascii 300),
  submitted-at: uint
})

;; Treasury contributions tracking
(define-map treasury-contributions principal uint)

;; Governance token balances
(define-map token-balances principal uint)

;; Project milestones
(define-map project-milestones {project-id: uint, milestone: uint} {
  description: (string-ascii 200),
  payment-amount: uint,
  is-completed: bool,
  completion-date: (optional uint),
  evidence: (optional (string-ascii 200))
})

;; Read-only functions

(define-read-only (get-project (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-contractor (contractor principal))
  (map-get? contractors contractor)
)

(define-read-only (get-project-vote (project-id uint) (voter principal))
  (map-get? votes {project-id: project-id, voter: voter})
)

(define-read-only (get-project-bid (project-id uint) (contractor principal))
  (map-get? project-bids {project-id: project-id, contractor: contractor})
)

(define-read-only (get-token-balance (account principal))
  (default-to u0 (map-get? token-balances account))
)

(define-read-only (get-treasury-balance)
  (var-get total-treasury)
)

(define-read-only (get-project-count)
  (var-get project-counter)
)

(define-read-only (is-voting-active (project-id uint))
  (match (map-get? projects project-id)
    project-data (and
      (is-eq (get status project-data) STATUS-VOTING)
      (<= stacks-block-height (get voting-ends project-data))
    )
    false
  )
)

;; Private functions

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-emergency-paused)
  (var-get emergency-pause)
)

(define-private (calculate-voting-power (voter principal))
  (get-token-balance voter)
)

;; Public functions

;; Initialize governance tokens for testing
(define-public (mint-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (map-set token-balances recipient 
      (+ (get-token-balance recipient) amount))
    (ok amount)
  )
)

;; Register as a contractor
(define-public (register-contractor (name (string-ascii 100)))
  (let ((contractor-id (+ (var-get contractor-counter) u1)))
    (asserts! (is-none (map-get? contractors tx-sender)) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set contractors tx-sender {
      id: contractor-id,
      name: name,
      reputation-score: u50, ;; Start with neutral score
      projects-completed: u0,
      total-earned: u0,
      is-verified: false,
      registration-date: stacks-block-height
    })
    (var-set contractor-counter contractor-id)
    (ok contractor-id)
  )
)

;; Verify a contractor (admin only)
(define-public (verify-contractor (contractor principal))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (match (map-get? contractors contractor)
      contractor-data (begin
        (map-set contractors contractor 
          (merge contractor-data {is-verified: true}))
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Create a new project proposal
(define-public (create-project 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (category uint)
    (priority uint)
    (estimated-cost uint)
    (total-milestones uint)
  )
  (let ((project-id (+ (var-get project-counter) u1)))
    (asserts! (not (is-emergency-paused)) ERR-UNAUTHORIZED)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (asserts! (> estimated-cost u0) ERR-INVALID-PARAMS)
    (asserts! (<= category CATEGORY-OTHER) ERR-INVALID-PARAMS)
    (asserts! (<= priority PRIORITY-LOW) ERR-INVALID-PARAMS)
    (asserts! (> total-milestones u0) ERR-INVALID-PARAMS)
    
    (map-set projects project-id {
      id: project-id,
      title: title,
      description: description,
      category: category,
      priority: priority,
      estimated-cost: estimated-cost,
      actual-cost: u0,
      proposer: tx-sender,
      contractor: none,
      status: STATUS-PROPOSED,
      votes-for: u0,
      votes-against: u0,
      voting-ends: u0,
      created-at: stacks-block-height,
      milestones-completed: u0,
      total-milestones: total-milestones
    })
    
    (var-set project-counter project-id)
    (ok project-id)
  )
)

;; Start voting on a project
(define-public (start-voting (project-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (match (map-get? projects project-id)
      project-data (begin
        (asserts! (is-eq (get status project-data) STATUS-PROPOSED) ERR-INVALID-PARAMS)
        (map-set projects project-id 
          (merge project-data {
            status: STATUS-VOTING,
            voting-ends: (+ stacks-block-height (var-get voting-period))
          }))
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Vote on a project
(define-public (vote-on-project (project-id uint) (vote bool))
  (let ((voting-power (calculate-voting-power tx-sender)))
    (asserts! (> voting-power u0) ERR-UNAUTHORIZED)
    (asserts! (is-voting-active project-id) ERR-VOTING-CLOSED)
    (asserts! (is-none (map-get? votes {project-id: project-id, voter: tx-sender})) ERR-ALREADY-VOTED)
    
    (match (map-get? projects project-id)
      project-data (begin
        ;; Record the vote
        (map-set votes {project-id: project-id, voter: tx-sender} {
          vote: vote,
          voting-power: voting-power,
          timestamp: stacks-block-height
        })
        
        ;; Update project vote counts
        (map-set projects project-id 
          (merge project-data {
            votes-for: (if vote 
              (+ (get votes-for project-data) voting-power)
              (get votes-for project-data)),
            votes-against: (if (not vote)
              (+ (get votes-against project-data) voting-power)
              (get votes-against project-data))
          }))
        
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Finalize voting and determine project approval
(define-public (finalize-voting (project-id uint))
  (match (map-get? projects project-id)
    project-data (begin
      (asserts! (is-eq (get status project-data) STATUS-VOTING) ERR-INVALID-PARAMS)
      (asserts! (>= stacks-block-height (get voting-ends project-data)) ERR-VOTING-OPEN)
      
      (let ((total-votes (+ (get votes-for project-data) (get votes-against project-data)))
            (approval-ratio (if (> total-votes u0) 
              (/ (* (get votes-for project-data) u100) total-votes) 
              u0)))
        
        (if (and (>= total-votes (var-get min-quorum)) (>= approval-ratio u60))
          ;; Project approved
          (begin
            (map-set projects project-id 
              (merge project-data {status: STATUS-APPROVED}))
            (ok "approved")
          )
          ;; Project rejected
          (begin
            (map-set projects project-id 
              (merge project-data {status: STATUS-REJECTED}))
            (ok "rejected")
          )
        )
      )
    )
    ERR-NOT-FOUND
  )
)

;; Submit bid for approved project
(define-public (submit-bid 
    (project-id uint)
    (bid-amount uint)
    (timeline-days uint)
    (description (string-ascii 300))
  )
  (begin
    (asserts! (is-some (map-get? contractors tx-sender)) ERR-NOT-CONTRACTOR)
    (match (map-get? projects project-id)
      project-data (begin
        (asserts! (is-eq (get status project-data) STATUS-APPROVED) ERR-PROJECT-NOT-ACTIVE)
        (asserts! (> bid-amount u0) ERR-INVALID-PARAMS)
        (asserts! (> timeline-days u0) ERR-INVALID-PARAMS)
        
        (map-set project-bids {project-id: project-id, contractor: tx-sender} {
          bid-amount: bid-amount,
          timeline-days: timeline-days,
          description: description,
          submitted-at: stacks-block-height
        })
        
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Award project to contractor
(define-public (award-project (project-id uint) (contractor principal))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (is-some (map-get? project-bids {project-id: project-id, contractor: contractor})) ERR-NOT-FOUND)
    
    (match (map-get? projects project-id)
      project-data (begin
        (asserts! (is-eq (get status project-data) STATUS-APPROVED) ERR-PROJECT-NOT-ACTIVE)
        
        (map-set projects project-id 
          (merge project-data {
            contractor: (some contractor),
            status: STATUS-IN-PROGRESS
          }))
        
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Complete project milestone
(define-public (complete-milestone 
    (project-id uint)
    (milestone uint)
    (evidence (string-ascii 200))
  )
  (match (map-get? projects project-id)
    project-data (begin
      (asserts! (is-eq (some tx-sender) (get contractor project-data)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get status project-data) STATUS-IN-PROGRESS) ERR-PROJECT-NOT-ACTIVE)
      
      ;; Mark milestone as completed
      (match (map-get? project-milestones {project-id: project-id, milestone: milestone})
        milestone-data (begin
          (map-set project-milestones {project-id: project-id, milestone: milestone}
            (merge milestone-data {
              is-completed: true,
              completion-date: (some stacks-block-height),
              evidence: (some evidence)
            }))
          
          ;; Update project milestone count
          (map-set projects project-id 
            (merge project-data {
              milestones-completed: (+ (get milestones-completed project-data) u1)
            }))
          
          (ok true)
        )
        ERR-NOT-FOUND
      )
    )
    ERR-NOT-FOUND
  )
)

;; Add funds to treasury
(define-public (contribute-to-treasury (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (var-set total-treasury (+ (var-get total-treasury) amount))
    (map-set treasury-contributions tx-sender 
      (+ (default-to u0 (map-get? treasury-contributions tx-sender)) amount))
    
    (ok amount)
  )
)

;; Emergency pause (admin only)
(define-public (toggle-emergency-pause)
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set emergency-pause (not (var-get emergency-pause)))
    (ok (var-get emergency-pause))
  )
)

;; title: works-dao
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

