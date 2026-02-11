;; VaxDAO Core Smart Contract
;; A decentralized autonomous organization for funding vaccination outreach in low-income zones

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-insufficient-tokens (err u103))
(define-constant err-proposal-not-found (err u104))
(define-constant err-proposal-expired (err u105))
(define-constant err-proposal-active (err u106))
(define-constant err-already-voted (err u107))
(define-constant err-invalid-vote (err u108))
(define-constant err-proposal-not-passed (err u109))
(define-constant err-proposal-already-executed (err u110))
(define-constant err-insufficient-deposit (err u111))
(define-constant err-invalid-amount (err u112))
(define-constant err-transfer-failed (err u113))
(define-constant err-program-not-found (err u114))
(define-constant err-milestone-not-found (err u115))
(define-constant err-milestone-already-completed (err u116))
(define-constant err-unauthorized (err u117))
(define-constant err-invalid-parameters (err u118))

;; Governance parameters
(define-data-var proposal-deposit uint u1000000) ;; 1 STX in microSTX
(define-data-var voting-period uint u1440) ;; blocks (~10 days)
(define-data-var quorum-threshold uint u20) ;; 20% of total tokens
(define-data-var approval-threshold uint u51) ;; 51% approval needed
(define-data-var min-tokens-to-vote uint u1)

;; Data variables
(define-data-var next-proposal-id uint u1)
(define-data-var next-program-id uint u1)
(define-data-var total-governance-tokens uint u0)
(define-data-var treasury-balance uint u0)

;; Data maps

;; Member management
(define-map members
    principal
    {
        tokens: uint,
        joined-at: uint,
        proposals-created: uint,
        votes-cast: uint
    }
)

;; Proposals
(define-map proposals
    uint
    {
        proposer: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        target-zone: (string-ascii 100),
        requested-amount: uint,
        duration-blocks: uint,
        beneficiary: principal,
        start-block: uint,
        end-block: uint,
        yes-votes: uint,
        no-votes: uint,
        executed: bool,
        passed: bool,
        deposit: uint
    }
)

;; Voting records
(define-map votes
    {proposal-id: uint, voter: principal}
    {vote: bool, weight: uint}
)

;; Funded programs
(define-map programs
    uint
    {
        proposal-id: uint,
        name: (string-ascii 100),
        target-zone: (string-ascii 100),
        total-funding: uint,
        disbursed: uint,
        start-block: uint,
        beneficiary: principal,
        active: bool,
        milestones-completed: uint,
        total-milestones: uint
    }
)

;; Milestone tracking
(define-map milestones
    {program-id: uint, milestone-id: uint}
    {
        description: (string-ascii 200),
        amount: uint,
        completed: bool,
        completion-block: uint
    }
)

;; Treasury contributions
(define-map contributions
    principal
    uint
)

;; Read-only functions

(define-read-only (get-member (account principal))
    (map-get? members account)
)

(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-program (program-id uint))
    (map-get? programs program-id)
)

(define-read-only (get-milestone (program-id uint) (milestone-id uint))
    (map-get? milestones {program-id: program-id, milestone-id: milestone-id})
)

(define-read-only (get-contribution (account principal))
    (default-to u0 (map-get? contributions account))
)

(define-read-only (get-treasury-balance)
    (var-get treasury-balance)
)

(define-read-only (get-total-tokens)
    (var-get total-governance-tokens)
)

(define-read-only (get-governance-parameters)
    {
        proposal-deposit: (var-get proposal-deposit),
        voting-period: (var-get voting-period),
        quorum-threshold: (var-get quorum-threshold),
        approval-threshold: (var-get approval-threshold),
        min-tokens-to-vote: (var-get min-tokens-to-vote)
    }
)

(define-read-only (is-member (account principal))
    (is-some (map-get? members account))
)

(define-read-only (get-voting-power (account principal))
    (match (map-get? members account)
        member (get tokens member)
        u0
    )
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? votes {proposal-id: proposal-id, voter: voter}))
)

(define-read-only (is-proposal-active (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal
            (and 
                (>= stacks-block-height (get start-block proposal))
                (<= stacks-block-height (get end-block proposal))
                (not (get executed proposal))
            )
        false
    )
)

(define-read-only (calculate-quorum (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal
            (let
                (
                    (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
                    (total-tokens (var-get total-governance-tokens))
                    (required-votes (/ (* total-tokens (var-get quorum-threshold)) u100))
                )
                (>= total-votes required-votes)
            )
        false
    )
)

(define-read-only (calculate-approval (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal
            (let
                (
                    (yes-votes (get yes-votes proposal))
                    (total-votes (+ yes-votes (get no-votes proposal)))
                )
                (if (> total-votes u0)
                    (>= (/ (* yes-votes u100) total-votes) (var-get approval-threshold))
                    false
                )
            )
        false
    )
)

;; Public functions

;; Join DAO as member with token allocation
(define-public (join-dao (token-amount uint))
    (let
        (
            (caller tx-sender)
        )
        (asserts! (is-none (map-get? members caller)) err-already-member)
        (asserts! (> token-amount u0) err-invalid-amount)
        
        (map-set members caller
            {
                tokens: token-amount,
                joined-at: stacks-block-height,
                proposals-created: u0,
                votes-cast: u0
            }
        )
        
        (var-set total-governance-tokens (+ (var-get total-governance-tokens) token-amount))
        (ok true)
    )
)

;; Contribute to treasury
(define-public (contribute (amount uint))
    (let
        (
            (caller tx-sender)
            (current-contribution (get-contribution caller))
        )
        (asserts! (> amount u0) err-invalid-amount)
        
        (try! (stx-transfer? amount caller (as-contract tx-sender)))
        
        (map-set contributions caller (+ current-contribution amount))
        (var-set treasury-balance (+ (var-get treasury-balance) amount))
        
        (ok true)
    )
)

;; Create a proposal for vaccination outreach program
(define-public (create-proposal
    (title (string-ascii 100))
    (description (string-ascii 500))
    (target-zone (string-ascii 100))
    (requested-amount uint)
    (duration-blocks uint)
    (beneficiary principal)
)
    (let
        (
            (caller tx-sender)
            (proposal-id (var-get next-proposal-id))
            (deposit-amount (var-get proposal-deposit))
            (member-data (unwrap! (map-get? members caller) err-not-member))
        )
        (asserts! (> requested-amount u0) err-invalid-parameters)
        (asserts! (> duration-blocks u0) err-invalid-parameters)
        (asserts! (<= requested-amount (var-get treasury-balance)) err-invalid-amount)
        
        ;; Transfer deposit
        (try! (stx-transfer? deposit-amount caller (as-contract tx-sender)))
        
        ;; Create proposal
        (map-set proposals proposal-id
            {
                proposer: caller,
                title: title,
                description: description,
                target-zone: target-zone,
                requested-amount: requested-amount,
                duration-blocks: duration-blocks,
                beneficiary: beneficiary,
                start-block: stacks-block-height,
                end-block: (+ stacks-block-height (var-get voting-period)),
                yes-votes: u0,
                no-votes: u0,
                executed: false,
                passed: false,
                deposit: deposit-amount
            }
        )
        
        ;; Update member stats
        (map-set members caller
            (merge member-data {proposals-created: (+ (get proposals-created member-data) u1)})
        )
        
        (var-set next-proposal-id (+ proposal-id u1))
        (ok proposal-id)
    )
)

;; Vote on a proposal
(define-public (vote (proposal-id uint) (vote-yes bool))
    (let
        (
            (caller tx-sender)
            (member-data (unwrap! (map-get? members caller) err-not-member))
            (voting-power (get tokens member-data))
            (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
        )
        (asserts! (>= voting-power (var-get min-tokens-to-vote)) err-insufficient-tokens)
        (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: caller})) err-already-voted)
        (asserts! (is-proposal-active proposal-id) err-proposal-expired)
        
        ;; Record vote
        (map-set votes
            {proposal-id: proposal-id, voter: caller}
            {vote: vote-yes, weight: voting-power}
        )
        
        ;; Update proposal vote counts
        (map-set proposals proposal-id
            (if vote-yes
                (merge proposal {yes-votes: (+ (get yes-votes proposal) voting-power)})
                (merge proposal {no-votes: (+ (get no-votes proposal) voting-power)})
            )
        )
        
        ;; Update member stats
        (map-set members caller
            (merge member-data {votes-cast: (+ (get votes-cast member-data) u1)})
        )
        
        (ok true)
    )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
    (let
        (
            (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
            (program-id (var-get next-program-id))
        )
        (asserts! (not (get executed proposal)) err-proposal-already-executed)
        (asserts! (> stacks-block-height (get end-block proposal)) err-proposal-active)
        
        ;; Check if proposal passed
        (let
            (
                (quorum-met (calculate-quorum proposal-id))
                (approved (calculate-approval proposal-id))
                (passed (and quorum-met approved))
            )
            
            ;; Update proposal status
            (map-set proposals proposal-id
                (merge proposal {executed: true, passed: passed})
            )
            
            (if passed
                (begin
                    ;; Create funded program
                    (map-set programs program-id
                        {
                            proposal-id: proposal-id,
                            name: (get title proposal),
                            target-zone: (get target-zone proposal),
                            total-funding: (get requested-amount proposal),
                            disbursed: u0,
                            start-block: stacks-block-height,
                            beneficiary: (get beneficiary proposal),
                            active: true,
                            milestones-completed: u0,
                            total-milestones: u0
                        }
                    )
                    
                    (var-set next-program-id (+ program-id u1))
                    
                    ;; Return deposit to proposer
                    (try! (as-contract (stx-transfer? (get deposit proposal) tx-sender (get proposer proposal))))
                    
                    (ok {success: true, program-id: program-id})
                )
                ;; Proposal failed - deposit stays in treasury
                (ok {success: false, program-id: u0})
            )
        )
    )
)

;; Add milestone to program
(define-public (add-milestone (program-id uint) (description (string-ascii 200)) (amount uint))
    (let
        (
            (caller tx-sender)
            (program (unwrap! (map-get? programs program-id) err-program-not-found))
        )
        (asserts! (is-eq caller contract-owner) err-owner-only)
        (asserts! (get active program) err-invalid-parameters)
        
        (let
            (
                (milestone-id (+ (get total-milestones program) u1))
            )
            (map-set milestones
                {program-id: program-id, milestone-id: milestone-id}
                {
                    description: description,
                    amount: amount,
                    completed: false,
                    completion-block: u0
                }
            )
            
            (map-set programs program-id
                (merge program {total-milestones: milestone-id})
            )
            
            (ok milestone-id)
        )
    )
)

;; Complete milestone and release funds
(define-public (complete-milestone (program-id uint) (milestone-id uint))
    (let
        (
            (caller tx-sender)
            (program (unwrap! (map-get? programs program-id) err-program-not-found))
            (milestone (unwrap! (map-get? milestones {program-id: program-id, milestone-id: milestone-id}) err-milestone-not-found))
        )
        (asserts! (is-eq caller contract-owner) err-owner-only)
        (asserts! (not (get completed milestone)) err-milestone-already-completed)
        (asserts! (get active program) err-invalid-parameters)
        
        (let
            (
                (amount (get amount milestone))
                (beneficiary (get beneficiary program))
                (new-disbursed (+ (get disbursed program) amount))
            )
            (asserts! (<= new-disbursed (get total-funding program)) err-invalid-amount)
            
            ;; Transfer funds to beneficiary
            (try! (as-contract (stx-transfer? amount tx-sender beneficiary)))
            
            ;; Update milestone
            (map-set milestones
                {program-id: program-id, milestone-id: milestone-id}
                (merge milestone {completed: true, completion-block: stacks-block-height})
            )
            
            ;; Update program
            (map-set programs program-id
                (merge program 
                    {
                        disbursed: new-disbursed,
                        milestones-completed: (+ (get milestones-completed program) u1)
                    }
                )
            )
            
            (var-set treasury-balance (- (var-get treasury-balance) amount))
            
            (ok true)
        )
    )
)

;; Close completed program
(define-public (close-program (program-id uint))
    (let
        (
            (caller tx-sender)
            (program (unwrap! (map-get? programs program-id) err-program-not-found))
        )
        (asserts! (is-eq caller contract-owner) err-owner-only)
        (asserts! (get active program) err-invalid-parameters)
        
        (map-set programs program-id
            (merge program {active: false})
        )
        
        (ok true)
    )
)

;; Administrative functions

(define-public (set-proposal-deposit (new-deposit uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set proposal-deposit new-deposit)
        (ok true)
    )
)

(define-public (set-voting-period (new-period uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-period u0) err-invalid-parameters)
        (var-set voting-period new-period)
        (ok true)
    )
)

(define-public (set-quorum-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-threshold u100) err-invalid-parameters)
        (var-set quorum-threshold new-threshold)
        (ok true)
    )
)

(define-public (set-approval-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (and (> new-threshold u0) (<= new-threshold u100)) err-invalid-parameters)
        (var-set approval-threshold new-threshold)
        (ok true)
    )
)

(define-public (set-min-tokens-to-vote (new-minimum uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set min-tokens-to-vote new-minimum)
        (ok true)
    )
)

;; title: vax-dao-core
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

