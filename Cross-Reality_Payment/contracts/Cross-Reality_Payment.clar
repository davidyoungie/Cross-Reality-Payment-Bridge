;; Cross-Reality Payment Bridge
;; A smart contract system for handling payments across virtual worlds and metaverse platforms

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-balance (err u101))
(define-constant err-invalid-reality (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-bridge-paused (err u104))
(define-constant err-reality-not-registered (err u105))
(define-constant err-invalid-recipient (err u106))

;; Data Variables
(define-data-var bridge-paused bool false)
(define-data-var total-realities uint u0)
(define-data-var total-transactions uint u0)
(define-data-var bridge-fee-rate uint u100) ;; 1% = 100 basis points
(define-data-var current-timestamp uint u0) ;; Manual timestamp counter

;; Data Maps
(define-map realities
  { reality-id: uint }
  {
    name: (string-ascii 64),
    currency-symbol: (string-ascii 16),
    exchange-rate: uint, ;; Rate to STX (in micro-STX)
    is-active: bool,
    total-volume: uint,
    registered-at: uint
  }
)

(define-map user-balances
  { user: principal, reality-id: uint }
  { balance: uint }
)

(define-map cross-reality-transactions
  { tx-id: uint }
  {
    sender: principal,
    recipient: principal,
    from-reality: uint,
    to-reality: uint,
    amount: uint,
    converted-amount: uint,
    fee-paid: uint,
    timestamp: uint,
    status: (string-ascii 16)
  }
)

(define-map reality-admins
  { reality-id: uint, admin: principal }
  { authorized: bool }
)

;; Read-only functions

(define-read-only (get-reality-info (reality-id uint))
  (map-get? realities { reality-id: reality-id })
)

(define-read-only (get-user-balance (user principal) (reality-id uint))
  (default-to u0 (get balance (map-get? user-balances { user: user, reality-id: reality-id })))
)

(define-read-only (get-transaction (tx-id uint))
  (map-get? cross-reality-transactions { tx-id: tx-id })
)

(define-read-only (get-bridge-status)
  {
    paused: (var-get bridge-paused),
    total-realities: (var-get total-realities),
    total-transactions: (var-get total-transactions),
    fee-rate: (var-get bridge-fee-rate)
  }
)

(define-read-only (calculate-cross-reality-amount (from-reality uint) (to-reality uint) (amount uint))
  (let (
    (from-rate (get exchange-rate (unwrap! (get-reality-info from-reality) (err err-reality-not-registered))))
    (to-rate (get exchange-rate (unwrap! (get-reality-info to-reality) (err err-reality-not-registered))))
  )
    (ok (/ (* amount from-rate) to-rate))
  )
)

(define-read-only (calculate-bridge-fee (amount uint))
  (/ (* amount (var-get bridge-fee-rate)) u10000)
)

;; Private functions

(define-private (increment-timestamp)
  (begin
    (var-set current-timestamp (+ (var-get current-timestamp) u1))
    (var-get current-timestamp)
  )
)

(define-private (is-reality-active (reality-id uint))
  (match (get-reality-info reality-id)
    reality-data (get is-active reality-data)
    false
  )
)

(define-private (update-user-balance (user principal) (reality-id uint) (new-balance uint))
  (map-set user-balances 
    { user: user, reality-id: reality-id }
    { balance: new-balance }
  )
)

;; Public functions

;; Register a new virtual reality/metaverse platform
(define-public (register-reality (name (string-ascii 64)) (currency-symbol (string-ascii 16)) (exchange-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> exchange-rate u0) err-invalid-amount)
    
    (let ((new-reality-id (+ (var-get total-realities) u1)))
      (map-set realities
        { reality-id: new-reality-id }
        {
          name: name,
          currency-symbol: currency-symbol,
          exchange-rate: exchange-rate,
          is-active: true,
          total-volume: u0,
          registered-at: (increment-timestamp)
        }
      )
      (var-set total-realities new-reality-id)
      (ok new-reality-id)
    )
  )
)

;; Deposit tokens into a specific reality balance
(define-public (deposit-to-reality (reality-id uint) (amount uint))
  (begin
    (asserts! (not (var-get bridge-paused)) err-bridge-paused)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-reality-active reality-id) err-reality-not-registered)
    
    ;; Transfer STX from user to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (let ((current-balance (get-user-balance tx-sender reality-id)))
      (update-user-balance tx-sender reality-id (+ current-balance amount))
      (ok true)
    )
  )
)

;; Withdraw tokens from a specific reality balance
(define-public (withdraw-from-reality (reality-id uint) (amount uint))
  (begin
    (asserts! (not (var-get bridge-paused)) err-bridge-paused)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-reality-active reality-id) err-reality-not-registered)
    
    (let ((current-balance (get-user-balance tx-sender reality-id)))
      (asserts! (>= current-balance amount) err-insufficient-balance)
      
      ;; Update balance
      (update-user-balance tx-sender reality-id (- current-balance amount))
      
      ;; Transfer STX back to user
      (as-contract (stx-transfer? amount tx-sender tx-sender))
    )
  )
)

;; Transfer tokens between realities (cross-reality bridge)
(define-public (cross-reality-transfer 
  (recipient principal) 
  (from-reality uint) 
  (to-reality uint) 
  (amount uint))
  (begin
    (asserts! (not (var-get bridge-paused)) err-bridge-paused)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-reality-active from-reality) err-reality-not-registered)
    (asserts! (is-reality-active to-reality) err-reality-not-registered)
    (asserts! (not (is-eq recipient tx-sender)) err-invalid-recipient)
    
    (let (
      (sender-balance (get-user-balance tx-sender from-reality))
      (converted-amount (unwrap! (calculate-cross-reality-amount from-reality to-reality amount) err-invalid-amount))
      (bridge-fee (calculate-bridge-fee amount))
      (net-amount (- amount bridge-fee))
      (net-converted-amount (unwrap! (calculate-cross-reality-amount from-reality to-reality net-amount) err-invalid-amount))
      (tx-id (+ (var-get total-transactions) u1))
    )
      (asserts! (>= sender-balance amount) err-insufficient-balance)
      
      ;; Update sender balance
      (update-user-balance tx-sender from-reality (- sender-balance amount))
      
      ;; Update recipient balance
      (let ((recipient-balance (get-user-balance recipient to-reality)))
        (update-user-balance recipient to-reality (+ recipient-balance net-converted-amount))
      )
      
      ;; Record transaction
      (map-set cross-reality-transactions
        { tx-id: tx-id }
        {
          sender: tx-sender,
          recipient: recipient,
          from-reality: from-reality,
          to-reality: to-reality,
          amount: amount,
          converted-amount: net-converted-amount,
          fee-paid: bridge-fee,
          timestamp: (increment-timestamp),
          status: "completed"
        }
      )
      
      ;; Update reality volumes
      (match (get-reality-info from-reality)
        from-reality-data 
        (map-set realities
          { reality-id: from-reality }
          (merge from-reality-data { total-volume: (+ (get total-volume from-reality-data) amount) })
        )
        false
      )
      
      (var-set total-transactions tx-id)
      (ok tx-id)
    )
  )
)

;; Batch transfer to multiple recipients across realities
(define-public (batch-cross-reality-transfer 
  (transfers (list 10 { recipient: principal, from-reality: uint, to-reality: uint, amount: uint })))
  (begin
    (asserts! (not (var-get bridge-paused)) err-bridge-paused)
    
    (fold process-batch-transfer transfers (ok (list)))
  )
)

(define-private (process-batch-transfer 
  (transfer { recipient: principal, from-reality: uint, to-reality: uint, amount: uint })
  (prev-result (response (list 10 uint) uint)))
  (match prev-result
    success-list
    (match (cross-reality-transfer 
             (get recipient transfer)
             (get from-reality transfer) 
             (get to-reality transfer) 
             (get amount transfer))
      tx-id (ok (unwrap-panic (as-max-len? (append success-list tx-id) u10)))
      error-code (err error-code)
    )
    error-code (err error-code)
  )
)

;; Admin functions

(define-public (update-reality-status (reality-id uint) (is-active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (match (get-reality-info reality-id)
      reality-data
      (begin
        (map-set realities
          { reality-id: reality-id }
          (merge reality-data { is-active: is-active })
        )
        (ok true)
      )
      (err u105) ;; err-reality-not-registered
    )
  )
)

(define-public (update-exchange-rate (reality-id uint) (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-amount)
    
    (match (get-reality-info reality-id)
      reality-data
      (begin
        (map-set realities
          { reality-id: reality-id }
          (merge reality-data { exchange-rate: new-rate })
        )
        (ok true)
      )
      (err u105) ;; err-reality-not-registered
    )
  )
)

(define-public (set-bridge-status (paused bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set bridge-paused paused)
    (ok true)
  )
)

(define-public (update-bridge-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u1000) err-invalid-amount) ;; Max 10% fee
    (var-set bridge-fee-rate new-rate)
    (ok true)
  )
)

;; Emergency functions

(define-public (emergency-withdraw (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (as-contract (stx-transfer? amount tx-sender contract-owner))
  )
)

;; Initialize with some default realities
(define-private (initialize-default-realities)
  (begin
    ;; VRChat equivalent
    (unwrap-panic (register-reality "MetaVerse World" "MVW" u1000000))
    ;; Horizon Worlds equivalent  
    (unwrap-panic (register-reality "Social Reality" "SRC" u800000))
    ;; Roblox equivalent
    (unwrap-panic (register-reality "Game Universe" "GUC" u500000))
    (ok true)
  )
)

;; Additional utility functions for timestamp management
(define-public (get-current-timestamp)
  (ok (var-get current-timestamp))
)

(define-public (manual-timestamp-update)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (increment-timestamp))
  )
)

;; Contract initialization
(initialize-default-realities)