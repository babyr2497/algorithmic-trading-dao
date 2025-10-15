;; Strategy Governance Contract
;; Manages strategy proposals, voting, risk parameters, and performance tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u100))
(define-constant err-invalid-strategy (err u101))
(define-constant err-voting-closed (err u102))
(define-constant err-insufficient-tokens (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-strategy-not-found (err u105))

;; Strategy status constants
(define-constant status-proposed u1)
(define-constant status-active u2)
(define-constant status-retired u3)
(define-constant status-rejected u4)

;; Data variables
(define-data-var next-strategy-id uint u1)
(define-data-var total-governance-tokens uint u1000000)
(define-data-var voting-duration uint u1440) ;; blocks
(define-data-var min-proposal-stake uint u10000)
(define-data-var quorum-threshold uint u300000) ;; 30% of total tokens

;; Data maps
(define-map governance-tokens principal uint)
(define-map strategies uint {
    creator: principal,
    name: (string-ascii 64),
    description: (string-ascii 256),
    risk-score: uint,
    capital-allocation: uint,
    status: uint,
    votes-for: uint,
    votes-against: uint,
    created-at: uint,
    voting-ends-at: uint,
    performance-score: uint
})
(define-map strategy-votes {strategy-id: uint, voter: principal} {weight: uint, vote: bool})
(define-map user-strategy-proposals principal uint)
(define-map strategy-performance uint {
    total-return: int,
    sharpe-ratio: int,
    max-drawdown: int,
    trades-count: uint,
    win-rate: uint,
    updated-at: uint
})
(define-map risk-parameters uint {
    max-position-size: uint,
    stop-loss-threshold: uint,
    volatility-limit: uint,
    correlation-limit: uint
})

;; Read-only functions
(define-read-only (get-strategy (strategy-id uint))
    (map-get? strategies strategy-id)
)

(define-read-only (get-governance-tokens (user principal))
    (default-to u0 (map-get? governance-tokens user))
)

(define-read-only (get-strategy-vote (strategy-id uint) (voter principal))
    (map-get? strategy-votes {strategy-id: strategy-id, voter: voter})
)

(define-read-only (get-strategy-performance (strategy-id uint))
    (map-get? strategy-performance strategy-id)
)

(define-read-only (get-risk-parameters (strategy-id uint))
    (map-get? risk-parameters strategy-id)
)

(define-read-only (calculate-voting-power (user principal))
    (let ((tokens (get-governance-tokens user)))
        tokens
    )
)

(define-read-only (is-voting-active (strategy-id uint))
    (match (map-get? strategies strategy-id)
        strategy 
            (and 
                (< stacks-block-height (get voting-ends-at strategy))
                (is-eq (get status strategy) status-proposed)
            )
        false
    )
)

(define-read-only (get-total-votes (strategy-id uint))
    (match (map-get? strategies strategy-id)
        strategy {
            votes-for: (get votes-for strategy),
            votes-against: (get votes-against strategy),
            total: (+ (get votes-for strategy) (get votes-against strategy))
        }
        {votes-for: u0, votes-against: u0, total: u0}
    )
)

;; Public functions
(define-public (initialize-governance-tokens)
    (begin
        (try! (mint-governance-tokens tx-sender u500000))
        (ok true)
    )
)

(define-public (mint-governance-tokens (recipient principal) (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (let ((current-balance (get-governance-tokens recipient)))
            (map-set governance-tokens recipient (+ current-balance amount))
            (var-set total-governance-tokens (+ (var-get total-governance-tokens) amount))
            (ok amount)
        )
    )
)

(define-public (propose-strategy 
    (name (string-ascii 64)) 
    (description (string-ascii 256))
    (risk-score uint)
    (capital-allocation uint)
    (max-position-size uint)
    (stop-loss-threshold uint)
    (volatility-limit uint)
    (correlation-limit uint)
)
    (let (
        (strategy-id (var-get next-strategy-id))
        (proposer-tokens (get-governance-tokens tx-sender))
        (voting-end (+ stacks-block-height (var-get voting-duration)))
    )
        (asserts! (>= proposer-tokens (var-get min-proposal-stake)) err-insufficient-tokens)
        (asserts! (<= risk-score u100) err-invalid-strategy)
        (asserts! (<= capital-allocation u1000000) err-invalid-strategy)
        
        ;; Create strategy
        (map-set strategies strategy-id {
            creator: tx-sender,
            name: name,
            description: description,
            risk-score: risk-score,
            capital-allocation: capital-allocation,
            status: status-proposed,
            votes-for: u0,
            votes-against: u0,
            created-at: stacks-block-height,
            voting-ends-at: voting-end,
            performance-score: u0
        })
        
        ;; Set risk parameters
        (map-set risk-parameters strategy-id {
            max-position-size: max-position-size,
            stop-loss-threshold: stop-loss-threshold,
            volatility-limit: volatility-limit,
            correlation-limit: correlation-limit
        })
        
        ;; Track user proposals
        (map-set user-strategy-proposals tx-sender 
            (+ (default-to u0 (map-get? user-strategy-proposals tx-sender)) u1)
        )
        
        ;; Update next strategy ID
        (var-set next-strategy-id (+ strategy-id u1))
        (ok strategy-id)
    )
)

(define-public (vote-on-strategy (strategy-id uint) (vote bool))
    (let (
        (voter-tokens (get-governance-tokens tx-sender))
        (existing-vote (map-get? strategy-votes {strategy-id: strategy-id, voter: tx-sender}))
    )
        (asserts! (> voter-tokens u0) err-insufficient-tokens)
        (asserts! (is-none existing-vote) err-already-voted)
        (asserts! (is-voting-active strategy-id) err-voting-closed)
        
        (match (map-get? strategies strategy-id)
            strategy
            (let (
                (new-votes-for (if vote (+ (get votes-for strategy) voter-tokens) (get votes-for strategy)))
                (new-votes-against (if vote (get votes-against strategy) (+ (get votes-against strategy) voter-tokens)))
            )
                ;; Record vote
                (map-set strategy-votes 
                    {strategy-id: strategy-id, voter: tx-sender}
                    {weight: voter-tokens, vote: vote}
                )
                
                ;; Update strategy votes
                (map-set strategies strategy-id 
                    (merge strategy {
                        votes-for: new-votes-for,
                        votes-against: new-votes-against
                    })
                )
                (ok true)
            )
            err-strategy-not-found
        )
    )
)

(define-public (finalize-strategy-vote (strategy-id uint))
    (match (map-get? strategies strategy-id)
        strategy
        (let (
            (total-votes (+ (get votes-for strategy) (get votes-against strategy)))
            (votes-for (get votes-for strategy))
            (quorum (var-get quorum-threshold))
        )
            (asserts! (>= stacks-block-height (get voting-ends-at strategy)) err-voting-closed)
            (asserts! (is-eq (get status strategy) status-proposed) err-invalid-strategy)
            
            (if (and (>= total-votes quorum) (> votes-for (get votes-against strategy)))
                ;; Strategy approved
                (begin
                    (map-set strategies strategy-id (merge strategy {status: status-active}))
                    (ok {approved: true, status: status-active})
                )
                ;; Strategy rejected
                (begin
                    (map-set strategies strategy-id (merge strategy {status: status-rejected}))
                    (ok {approved: false, status: status-rejected})
                )
            )
        )
        err-strategy-not-found
    )
)

(define-public (update-strategy-performance 
    (strategy-id uint)
    (total-return int)
    (sharpe-ratio int)
    (max-drawdown int)
    (trades-count uint)
    (win-rate uint)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        
        (match (map-get? strategies strategy-id)
            strategy
            (begin
                (asserts! (is-eq (get status strategy) status-active) err-invalid-strategy)
                
                ;; Update performance metrics
                (map-set strategy-performance strategy-id {
                    total-return: total-return,
                    sharpe-ratio: sharpe-ratio,
                    max-drawdown: max-drawdown,
                    trades-count: trades-count,
                    win-rate: win-rate,
                    updated-at: stacks-block-height
                })
                
                ;; Calculate and update performance score (0-100 scale)
                (let ((performance-score (calculate-performance-score total-return sharpe-ratio max-drawdown win-rate)))
                    (map-set strategies strategy-id (merge strategy {performance-score: performance-score}))
                    (ok performance-score)
                )
            )
            err-strategy-not-found
        )
    )
)

(define-public (retire-strategy (strategy-id uint))
    (match (map-get? strategies strategy-id)
        strategy
        (begin
            (asserts! (or 
                (is-eq tx-sender (get creator strategy))
                (is-eq tx-sender contract-owner)
            ) err-unauthorized)
            (asserts! (is-eq (get status strategy) status-active) err-invalid-strategy)
            
            (map-set strategies strategy-id (merge strategy {status: status-retired}))
            (ok true)
        )
        err-strategy-not-found
    )
)

(define-public (update-governance-parameters (new-voting-duration uint) (new-quorum uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (var-set voting-duration new-voting-duration)
        (var-set quorum-threshold new-quorum)
        (ok true)
    )
)

;; Private functions
(define-private (min-uint (a uint) (b uint))
    (if (<= a b) a b)
)

(define-private (calculate-performance-score (total-return int) (sharpe-ratio int) (max-drawdown int) (win-rate uint))
    (let (
        (return-score (if (> total-return 0) (min-uint (/ (to-uint total-return) u100) u40) u0))
        (sharpe-score (if (> sharpe-ratio 0) (min-uint (/ (to-uint sharpe-ratio) u50) u30) u0))
        (drawdown-score (if (< max-drawdown 0) (min-uint (- u20 (/ (to-uint (- max-drawdown)) u500)) u20) u20))
        (win-rate-score (if (> win-rate u50) (min-uint (/ win-rate u10) u10) u0))
    )
        (+ return-score sharpe-score drawdown-score win-rate-score)
    )
)

;; title: strategy-governance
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

