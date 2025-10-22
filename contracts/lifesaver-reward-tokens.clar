;; lifesaver-reward-tokens
;; Incentivize medical supply donors, CPR trainers, and emergency responders

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-invalid-input (err u402))
(define-constant err-insufficient-balance (err u403))
(define-constant err-unauthorized (err u404))
(define-constant err-already-claimed (err u405))

;; Token parameters
(define-constant token-name "Lifesaver Reward Token")
(define-constant token-symbol "LIFE")
(define-constant token-decimals u6)

;; Reward amounts
(define-constant reward-supply-donation u100000000) ;; 100 tokens
(define-constant reward-training-session u50000000) ;; 50 tokens
(define-constant reward-emergency-response u200000000) ;; 200 tokens
(define-constant reward-station-maintenance u75000000) ;; 75 tokens
(define-constant reward-monthly-volunteer u150000000) ;; 150 tokens

;; Data Variables
(define-data-var total-supply uint u0)
(define-data-var reward-claim-counter uint u0)
(define-data-var achievement-counter uint u0)

;; Data Maps
(define-map token-balances
  { account: principal }
  { balance: uint }
)

(define-map reward-claims
  { claim-id: uint }
  {
    claimant: principal,
    reward-type: (string-ascii 50),
    amount: uint,
    reference-id: uint,
    claimed-at: uint,
    approved-by: principal,
    description: (string-ascii 200)
  }
)

(define-map user-statistics
  { user: principal }
  {
    total-earned: uint,
    donations-made: uint,
    trainings-conducted: uint,
    responses-participated: uint,
    maintenance-sessions: uint,
    level: uint,
    joined-at: uint
  }
)

(define-map achievements
  { achievement-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 200),
    requirement-type: (string-ascii 50),
    requirement-value: uint,
    reward-amount: uint,
    badge-icon: (string-ascii 100)
  }
)

(define-map user-achievements
  { user: principal, achievement-id: uint }
  {
    earned: bool,
    earned-at: uint
  }
)

(define-map authorized-rewarders
  { rewarder: principal }
  { authorized: bool, region: uint }
)

(define-map leaderboard-entries
  { user: principal }
  {
    total-points: uint,
    rank: uint,
    last-updated: uint
  }
)

(define-map redemption-offers
  { offer-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 200),
    cost: uint,
    available: bool,
    total-redeemed: uint
  }
)

(define-map user-redemptions
  { user: principal, offer-id: uint }
  { redeemed: bool, redeemed-at: uint }
)

(define-data-var offer-counter uint u0)

;; Private Functions
(define-private (is-authorized-rewarder (caller principal))
  (or (is-eq caller contract-owner)
      (default-to false (get authorized (map-get? authorized-rewarders { rewarder: caller }))))
)

(define-private (mint-tokens (recipient principal) (amount uint))
  (let
    (
      (current-balance (default-to u0 (get balance (map-get? token-balances { account: recipient }))))
      (new-balance (+ current-balance amount))
    )
    (map-set token-balances
      { account: recipient }
      { balance: new-balance }
    )
    (var-set total-supply (+ (var-get total-supply) amount))
    (ok new-balance)
  )
)

(define-private (burn-tokens (account principal) (amount uint))
  (let
    (
      (current-balance (default-to u0 (get balance (map-get? token-balances { account: account }))))
    )
    (asserts! (>= current-balance amount) err-insufficient-balance)
    (map-set token-balances
      { account: account }
      { balance: (- current-balance amount) }
    )
    (var-set total-supply (- (var-get total-supply) amount))
    (ok true)
  )
)

(define-private (update-user-stats (user principal) (reward-type (string-ascii 50)) (amount uint))
  (let
    (
      (current-stats (default-to
        { total-earned: u0, donations-made: u0, trainings-conducted: u0, responses-participated: u0, maintenance-sessions: u0, level: u1, joined-at: stacks-block-height }
        (map-get? user-statistics { user: user })
      ))
    )
    (map-set user-statistics
      { user: user }
      (merge current-stats {
        total-earned: (+ (get total-earned current-stats) amount),
        donations-made: (if (is-eq reward-type "donation") (+ (get donations-made current-stats) u1) (get donations-made current-stats)),
        trainings-conducted: (if (is-eq reward-type "training") (+ (get trainings-conducted current-stats) u1) (get trainings-conducted current-stats)),
        responses-participated: (if (is-eq reward-type "response") (+ (get responses-participated current-stats) u1) (get responses-participated current-stats)),
        maintenance-sessions: (if (is-eq reward-type "maintenance") (+ (get maintenance-sessions current-stats) u1) (get maintenance-sessions current-stats)),
        level: (calculate-level (+ (get total-earned current-stats) amount))
      })
    )
    (ok true)
  )
)

(define-private (calculate-level (total-earned uint))
  (if (>= total-earned u1000000000) u10
    (if (>= total-earned u500000000) u9
      (if (>= total-earned u250000000) u8
        (if (>= total-earned u150000000) u7
          (if (>= total-earned u100000000) u6
            (if (>= total-earned u75000000) u5
              (if (>= total-earned u50000000) u4
                (if (>= total-earned u25000000) u3
                  (if (>= total-earned u10000000) u2 u1)
                )
              )
            )
          )
        )
      )
    )
  )
)

;; Public Functions - Reward Distribution
(define-public (claim-reward
  (reward-type (string-ascii 50))
  (reference-id uint)
  (description (string-ascii 200))
)
  (let
    (
      (claim-id (+ (var-get reward-claim-counter) u1))
      (amount (get-reward-amount reward-type))
    )
    (asserts! (> amount u0) err-invalid-input)
    (asserts! (is-authorized-rewarder tx-sender) err-unauthorized)
    
    (unwrap! (mint-tokens tx-sender amount) err-invalid-input)
    
    (map-set reward-claims
      { claim-id: claim-id }
      {
        claimant: tx-sender,
        reward-type: reward-type,
        amount: amount,
        reference-id: reference-id,
        claimed-at: stacks-block-height,
        approved-by: tx-sender,
        description: description
      }
    )
    
    (unwrap! (update-user-stats tx-sender reward-type amount) err-invalid-input)
    (var-set reward-claim-counter claim-id)
    (ok claim-id)
  )
)

(define-public (award-tokens
  (recipient principal)
  (amount uint)
  (reward-type (string-ascii 50))
  (reference-id uint)
  (description (string-ascii 200))
)
  (let ((claim-id (+ (var-get reward-claim-counter) u1)))
    (asserts! (is-authorized-rewarder tx-sender) err-unauthorized)
    (asserts! (> amount u0) err-invalid-input)
    
    (unwrap! (mint-tokens recipient amount) err-invalid-input)
    
    (map-set reward-claims
      { claim-id: claim-id }
      {
        claimant: recipient,
        reward-type: reward-type,
        amount: amount,
        reference-id: reference-id,
        claimed-at: stacks-block-height,
        approved-by: tx-sender,
        description: description
      }
    )
    
    (unwrap! (update-user-stats recipient reward-type amount) err-invalid-input)
    (var-set reward-claim-counter claim-id)
    (ok claim-id)
  )
)

(define-private (get-reward-amount (reward-type (string-ascii 50)))
  (if (is-eq reward-type "donation") reward-supply-donation
    (if (is-eq reward-type "training") reward-training-session
      (if (is-eq reward-type "response") reward-emergency-response
        (if (is-eq reward-type "maintenance") reward-station-maintenance
          (if (is-eq reward-type "volunteer") reward-monthly-volunteer u0)
        )
      )
    )
  )
)

;; Public Functions - Token Transfer
(define-public (transfer (amount uint) (sender principal) (recipient principal))
  (let
    (
      (sender-balance (default-to u0 (get balance (map-get? token-balances { account: sender }))))
    )
    (asserts! (is-eq tx-sender sender) err-unauthorized)
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    (asserts! (> amount u0) err-invalid-input)
    
    (map-set token-balances
      { account: sender }
      { balance: (- sender-balance amount) }
    )
    
    (let
      ((recipient-balance (default-to u0 (get balance (map-get? token-balances { account: recipient })))))
      (map-set token-balances
        { account: recipient }
        { balance: (+ recipient-balance amount) }
      )
    )
    (ok true)
  )
)

;; Public Functions - Achievements
(define-public (create-achievement
  (name (string-ascii 100))
  (description (string-ascii 200))
  (requirement-type (string-ascii 50))
  (requirement-value uint)
  (reward-amount uint)
  (badge-icon (string-ascii 100))
)
  (let ((achievement-id (+ (var-get achievement-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set achievements
      { achievement-id: achievement-id }
      {
        name: name,
        description: description,
        requirement-type: requirement-type,
        requirement-value: requirement-value,
        reward-amount: reward-amount,
        badge-icon: badge-icon
      }
    )
    (var-set achievement-counter achievement-id)
    (ok achievement-id)
  )
)

(define-public (claim-achievement (achievement-id uint))
  (let
    (
      (achievement (unwrap! (map-get? achievements { achievement-id: achievement-id }) err-not-found))
      (user-stats (unwrap! (map-get? user-statistics { user: tx-sender }) err-not-found))
      (already-claimed (default-to false (get earned (map-get? user-achievements { user: tx-sender, achievement-id: achievement-id }))))
    )
    (asserts! (not already-claimed) err-already-claimed)
    (asserts! (meets-achievement-requirement user-stats (get requirement-type achievement) (get requirement-value achievement)) err-invalid-input)
    
    (map-set user-achievements
      { user: tx-sender, achievement-id: achievement-id }
      { earned: true, earned-at: stacks-block-height }
    )
    
    (unwrap! (mint-tokens tx-sender (get reward-amount achievement)) err-invalid-input)
    (ok true)
  )
)

(define-private (meets-achievement-requirement (stats (tuple (total-earned uint) (donations-made uint) (trainings-conducted uint) (responses-participated uint) (maintenance-sessions uint) (level uint) (joined-at uint))) (req-type (string-ascii 50)) (req-value uint))
  (if (is-eq req-type "donations") (>= (get donations-made stats) req-value)
    (if (is-eq req-type "trainings") (>= (get trainings-conducted stats) req-value)
      (if (is-eq req-type "responses") (>= (get responses-participated stats) req-value)
        (if (is-eq req-type "total-earned") (>= (get total-earned stats) req-value) false)
      )
    )
  )
)

;; Public Functions - Redemption
(define-public (create-redemption-offer
  (title (string-ascii 100))
  (description (string-ascii 200))
  (cost uint)
)
  (let ((offer-id (+ (var-get offer-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set redemption-offers
      { offer-id: offer-id }
      {
        title: title,
        description: description,
        cost: cost,
        available: true,
        total-redeemed: u0
      }
    )
    (var-set offer-counter offer-id)
    (ok offer-id)
  )
)

(define-public (redeem-offer (offer-id uint))
  (let
    (
      (offer (unwrap! (map-get? redemption-offers { offer-id: offer-id }) err-not-found))
      (already-redeemed (default-to false (get redeemed (map-get? user-redemptions { user: tx-sender, offer-id: offer-id }))))
    )
    (asserts! (not already-redeemed) err-already-claimed)
    (asserts! (get available offer) err-invalid-input)
    
    (try! (burn-tokens tx-sender (get cost offer)))
    
    (map-set user-redemptions
      { user: tx-sender, offer-id: offer-id }
      { redeemed: true, redeemed-at: stacks-block-height }
    )
    
    (map-set redemption-offers
      { offer-id: offer-id }
      (merge offer { total-redeemed: (+ (get total-redeemed offer) u1) })
    )
    (ok true)
  )
)

(define-public (authorize-rewarder (rewarder principal) (region uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-rewarders
      { rewarder: rewarder }
      { authorized: true, region: region }
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-balance (account principal))
  (ok (default-to u0 (get balance (map-get? token-balances { account: account }))))
)

(define-read-only (get-total-supply)
  (ok (var-get total-supply))
)

(define-read-only (get-user-stats (user principal))
  (map-get? user-statistics { user: user })
)

(define-read-only (get-reward-claim (claim-id uint))
  (map-get? reward-claims { claim-id: claim-id })
)

(define-read-only (get-achievement (achievement-id uint))
  (map-get? achievements { achievement-id: achievement-id })
)

(define-read-only (has-earned-achievement (user principal) (achievement-id uint))
  (default-to false (get earned (map-get? user-achievements { user: user, achievement-id: achievement-id })))
)

(define-read-only (get-redemption-offer (offer-id uint))
  (map-get? redemption-offers { offer-id: offer-id })
)

(define-read-only (get-token-info)
  (ok {
    name: token-name,
    symbol: token-symbol,
    decimals: token-decimals,
    total-supply: (var-get total-supply)
  })
)

;; title: lifesaver-reward-tokens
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

