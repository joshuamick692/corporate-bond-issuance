;; Corporate Bond Issuance and Management Contract
;; Platform for companies to issue digital bonds with automated interest payments and maturity settlements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-BOND-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-FUNDS (err u102))
(define-constant ERR-BOND-MATURE (err u103))
(define-constant ERR-INVALID-PARAMETERS (err u104))
(define-constant ERR-BOND-NOT-ACTIVE (err u105))
(define-constant ERR-ALREADY-REDEEMED (err u106))
(define-constant ERR-NOT-MATURED (err u107))
(define-constant ERR-INSUFFICIENT-BALANCE (err u108))

;; Platform fee percentage (0.5%)
(define-constant PLATFORM-FEE-PERCENTAGE u50)
(define-constant PERCENTAGE-BASE u10000)

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var next-bond-id uint u1)
(define-data-var platform-treasury principal tx-sender)
(define-data-var total-bonds-issued uint u0)
(define-data-var total-volume-issued uint u0)
(define-data-var total-interest-paid uint u0)
(define-data-var platform-fees-collected uint u0)

;; Data Maps
(define-map bonds
    { bond-id: uint }
    {
        issuer: principal,
        principal-amount: uint,
        interest-rate: uint,
        maturity-date: uint,
        issue-date: uint,
        coupon-frequency: uint,
        status: (string-ascii 20),
        total-supply: uint,
        outstanding-supply: uint,
        last-interest-payment: uint,
        callable: bool,
        call-price: uint
    }
)

(define-map bond-holders
    { bond-id: uint, holder: principal }
    { balance: uint, last-claim: uint }
)

(define-map issuer-funds
    { bond-id: uint }
    {
        deposited: uint,
        interest-reserve: uint,
        principal-reserve: uint,
        available: uint
    }
)

(define-map bond-payments
    { bond-id: uint, payment-date: uint }
    {
        amount-per-bond: uint,
        total-amount: uint,
        processed: bool,
        payment-type: (string-ascii 15)
    }
)

(define-map issuer-registry
    { issuer: principal }
    {
        verified: bool,
        credit-rating: (string-ascii 5),
        bonds-issued: uint,
        total-raised: uint,
        default-history: uint
    }
)

(define-map authorized-operators
    { operator: principal }
    { authorized: bool }
)

;; Public Functions

;; Register as bond issuer
(define-public (register-issuer (credit-rating (string-ascii 5)))
    (begin
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        
        (map-set issuer-registry
            { issuer: tx-sender }
            {
                verified: true,
                credit-rating: credit-rating,
                bonds-issued: u0,
                total-raised: u0,
                default-history: u0
            }
        )
        
        (ok true)
    )
)

;; Issue a new corporate bond
(define-public (issue-bond
    (principal-amount uint)
    (interest-rate uint)
    (maturity-blocks uint)
    (coupon-frequency uint)
    (callable bool)
    (call-price uint)
    (total-supply uint))
    (let (
        (bond-id (var-get next-bond-id))
        (maturity-date (+ block-height maturity-blocks))
        (platform-fee (/ (* principal-amount PLATFORM-FEE-PERCENTAGE) PERCENTAGE-BASE))
        (issuer-data (unwrap! (map-get? issuer-registry { issuer: tx-sender }) ERR-NOT-AUTHORIZED))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (get verified issuer-data) ERR-NOT-AUTHORIZED)
        (asserts! (> principal-amount u0) ERR-INVALID-PARAMETERS)
        (asserts! (> interest-rate u0) ERR-INVALID-PARAMETERS)
        (asserts! (> maturity-blocks u0) ERR-INVALID-PARAMETERS)
        (asserts! (> total-supply u0) ERR-INVALID-PARAMETERS)
        (asserts! (> coupon-frequency u0) ERR-INVALID-PARAMETERS)
        
        ;; Calculate total interest needed for the bond lifetime
        (let (
            (total-interest-needed (calculate-total-interest principal-amount interest-rate maturity-blocks coupon-frequency))
            (total-funds-needed (+ principal-amount total-interest-needed platform-fee))
        )
            ;; Transfer initial funds from issuer
            (try! (stx-transfer? total-funds-needed tx-sender (as-contract tx-sender)))
            
            ;; Create bond record
            (map-set bonds
                { bond-id: bond-id }
                {
                    issuer: tx-sender,
                    principal-amount: principal-amount,
                    interest-rate: interest-rate,
                    maturity-date: maturity-date,
                    issue-date: block-height,
                    coupon-frequency: coupon-frequency,
                    status: "active",
                    total-supply: total-supply,
                    outstanding-supply: u0,
                    last-interest-payment: block-height,
                    callable: callable,
                    call-price: call-price
                }
            )
            
            ;; Set up issuer funds
            (map-set issuer-funds
                { bond-id: bond-id }
                {
                    deposited: total-funds-needed,
                    interest-reserve: total-interest-needed,
                    principal-reserve: principal-amount,
                    available: total-funds-needed
                }
            )
            
            ;; Update issuer registry
            (map-set issuer-registry
                { issuer: tx-sender }
                (merge issuer-data {
                    bonds-issued: (+ (get bonds-issued issuer-data) u1),
                    total-raised: (+ (get total-raised issuer-data) principal-amount)
                })
            )
            
            ;; Transfer platform fee
            (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get platform-treasury))))
            
            ;; Update statistics
            (var-set next-bond-id (+ bond-id u1))
            (var-set total-bonds-issued (+ (var-get total-bonds-issued) u1))
            (var-set total-volume-issued (+ (var-get total-volume-issued) principal-amount))
            (var-set platform-fees-collected (+ (var-get platform-fees-collected) platform-fee))
            
            (ok bond-id)
        )
    )
)

;; Purchase bonds
(define-public (purchase-bonds (bond-id uint) (amount uint))
    (let (
        (bond (unwrap! (map-get? bonds { bond-id: bond-id }) ERR-BOND-NOT-FOUND))
        (current-holder (default-to { balance: u0, last-claim: u0 }
                                   (map-get? bond-holders { bond-id: bond-id, holder: tx-sender })))
        (purchase-amount (/ (* (get principal-amount bond) amount) (get total-supply bond)))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status bond) "active") ERR-BOND-NOT-ACTIVE)
        (asserts! (> amount u0) ERR-INVALID-PARAMETERS)
        (asserts! (<= (+ (get outstanding-supply bond) amount) (get total-supply bond)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer payment from buyer to contract
        (try! (stx-transfer? purchase-amount tx-sender (as-contract tx-sender)))
        
        ;; Update bond holder record
        (map-set bond-holders
            { bond-id: bond-id, holder: tx-sender }
            {
                balance: (+ (get balance current-holder) amount),
                last-claim: block-height
            }
        )
        
        ;; Update bond outstanding supply
        (map-set bonds
            { bond-id: bond-id }
            (merge bond { outstanding-supply: (+ (get outstanding-supply bond) amount) })
        )
        
        (ok true)
    )
)

;; Process interest payment
(define-public (process-interest-payment (bond-id uint))
    (let (
        (bond (unwrap! (map-get? bonds { bond-id: bond-id }) ERR-BOND-NOT-FOUND))
        (funds (unwrap! (map-get? issuer-funds { bond-id: bond-id }) ERR-INSUFFICIENT-FUNDS))
        (blocks-since-last (- block-height (get last-interest-payment bond)))
        (payment-due (>= blocks-since-last (get coupon-frequency bond)))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status bond) "active") ERR-BOND-NOT-ACTIVE)
        (asserts! payment-due ERR-INVALID-PARAMETERS)
        (asserts! (< block-height (get maturity-date bond)) ERR-BOND-MATURE)
        
        (let (
            (interest-per-bond (calculate-interest-payment
                                (get principal-amount bond)
                                (get interest-rate bond)
                                (get coupon-frequency bond)))
            (total-interest-payment (* interest-per-bond (get outstanding-supply bond)))
        )
            (asserts! (>= (get interest-reserve funds) total-interest-payment) ERR-INSUFFICIENT-FUNDS)
            
            ;; Record payment
            (map-set bond-payments
                { bond-id: bond-id, payment-date: block-height }
                {
                    amount-per-bond: interest-per-bond,
                    total-amount: total-interest-payment,
                    processed: true,
                    payment-type: "interest"
                }
            )
            
            ;; Update bond last payment date
            (map-set bonds
                { bond-id: bond-id }
                (merge bond { last-interest-payment: block-height })
            )
            
            ;; Update funds
            (map-set issuer-funds
                { bond-id: bond-id }
                (merge funds {
                    interest-reserve: (- (get interest-reserve funds) total-interest-payment),
                    available: (- (get available funds) total-interest-payment)
                })
            )
            
            ;; Update statistics
            (var-set total-interest-paid (+ (var-get total-interest-paid) total-interest-payment))
            
            (ok total-interest-payment)
        )
    )
)

;; Claim interest payment
(define-public (claim-interest (bond-id uint))
    (let (
        (holder-data (unwrap! (map-get? bond-holders { bond-id: bond-id, holder: tx-sender }) ERR-NOT-AUTHORIZED))
        (payment (map-get? bond-payments { bond-id: bond-id, payment-date: block-height }))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        
        (match payment
            payment-data
                (let (
                    (holder-share (* (get amount-per-bond payment-data) (get balance holder-data)))
                )
                    ;; Transfer interest payment to holder
                    (try! (as-contract (stx-transfer? holder-share tx-sender tx-sender)))
                    
                    ;; Update holder's last claim
                    (map-set bond-holders
                        { bond-id: bond-id, holder: tx-sender }
                        (merge holder-data { last-claim: block-height })
                    )
                    
                    (ok holder-share)
                )
            (ok u0)
        )
    )
)

;; Redeem bonds at maturity
(define-public (redeem-bonds (bond-id uint))
    (let (
        (bond (unwrap! (map-get? bonds { bond-id: bond-id }) ERR-BOND-NOT-FOUND))
        (holder-data (unwrap! (map-get? bond-holders { bond-id: bond-id, holder: tx-sender }) ERR-NOT-AUTHORIZED))
        (funds (unwrap! (map-get? issuer-funds { bond-id: bond-id }) ERR-INSUFFICIENT-FUNDS))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (>= block-height (get maturity-date bond)) ERR-NOT-MATURED)
        (asserts! (> (get balance holder-data) u0) ERR-INSUFFICIENT-BALANCE)
        
        (let (
            (principal-per-bond (/ (get principal-amount bond) (get total-supply bond)))
            (redemption-amount (* principal-per-bond (get balance holder-data)))
        )
            (asserts! (>= (get principal-reserve funds) redemption-amount) ERR-INSUFFICIENT-FUNDS)
            
            ;; Transfer principal to bond holder
            (try! (as-contract (stx-transfer? redemption-amount tx-sender tx-sender)))
            
            ;; Update holder balance to zero
            (map-set bond-holders
                { bond-id: bond-id, holder: tx-sender }
                (merge holder-data { balance: u0 })
            )
            
            ;; Update funds
            (map-set issuer-funds
                { bond-id: bond-id }
                (merge funds {
                    principal-reserve: (- (get principal-reserve funds) redemption-amount),
                    available: (- (get available funds) redemption-amount)
                })
            )
            
            ;; Update bond outstanding supply
            (map-set bonds
                { bond-id: bond-id }
                (merge bond { outstanding-supply: (- (get outstanding-supply bond) (get balance holder-data)) })
            )
            
            (ok redemption-amount)
        )
    )
)

;; Call bonds early (if callable)
(define-public (call-bonds (bond-id uint))
    (let (
        (bond (unwrap! (map-get? bonds { bond-id: bond-id }) ERR-BOND-NOT-FOUND))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq tx-sender (get issuer bond)) ERR-NOT-AUTHORIZED)
        (asserts! (get callable bond) ERR-INVALID-PARAMETERS)
        (asserts! (< block-height (get maturity-date bond)) ERR-BOND-MATURE)
        
        ;; Mark bond as called
        (map-set bonds
            { bond-id: bond-id }
            (merge bond { status: "called" })
        )
        
        (ok true)
    )
)

;; Transfer bonds between holders
(define-public (transfer-bonds (bond-id uint) (recipient principal) (amount uint))
    (let (
        (sender-data (unwrap! (map-get? bond-holders { bond-id: bond-id, holder: tx-sender }) ERR-NOT-AUTHORIZED))
        (recipient-data (default-to { balance: u0, last-claim: u0 }
                                   (map-get? bond-holders { bond-id: bond-id, holder: recipient })))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (>= (get balance sender-data) amount) ERR-INSUFFICIENT-BALANCE)
        (asserts! (> amount u0) ERR-INVALID-PARAMETERS)
        
        ;; Update sender balance
        (map-set bond-holders
            { bond-id: bond-id, holder: tx-sender }
            (merge sender-data { balance: (- (get balance sender-data) amount) })
        )
        
        ;; Update recipient balance
        (map-set bond-holders
            { bond-id: bond-id, holder: recipient }
            { balance: (+ (get balance recipient-data) amount), last-claim: block-height }
        )
        
        (ok true)
    )
)

;; Emergency pause contract
(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

;; Resume contract
(define-public (resume-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (var-set contract-paused false)
        (ok true)
    )
)

;; Private Functions

;; Calculate total interest needed for bond lifetime
(define-private (calculate-total-interest (principal uint) (rate uint) (maturity-blocks uint) (frequency uint))
    (let (
        (payment-periods (/ maturity-blocks frequency))
        (interest-per-period (/ (* principal rate) (* frequency u100)))
    )
        (* interest-per-period payment-periods)
    )
)

;; Calculate interest payment per period
(define-private (calculate-interest-payment (principal uint) (rate uint) (frequency uint))
    (/ (* principal rate) (* frequency u100))
)

;; Read-only Functions

;; Get bond details
(define-read-only (get-bond (bond-id uint))
    (map-get? bonds { bond-id: bond-id })
)

;; Get bond holder information
(define-read-only (get-bond-holder (bond-id uint) (holder principal))
    (map-get? bond-holders { bond-id: bond-id, holder: holder })
)

;; Get issuer funds
(define-read-only (get-issuer-funds (bond-id uint))
    (map-get? issuer-funds { bond-id: bond-id })
)

;; Get bond payment information
(define-read-only (get-bond-payment (bond-id uint) (payment-date uint))
    (map-get? bond-payments { bond-id: bond-id, payment-date: payment-date })
)

;; Get issuer information
(define-read-only (get-issuer-info (issuer principal))
    (map-get? issuer-registry { issuer: issuer })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-bonds: (- (var-get next-bond-id) u1),
        total-bonds-issued: (var-get total-bonds-issued),
        total-volume-issued: (var-get total-volume-issued),
        total-interest-paid: (var-get total-interest-paid),
        platform-fees-collected: (var-get platform-fees-collected),
        contract-paused: (var-get contract-paused)
    }
)


;; title: bond-management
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

