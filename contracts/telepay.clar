;;
;; TelePay - Blockchain Telehealth Payments
;; Transparent on-chain consultation billing (no cross-contract calls, no traits)
;;
;; Clarity: v3 (see Clarinet.toml)
;;

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Constants & error codes
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-constant CONTRACT-NAME "telepay")
(define-constant CONTRACT-VERSION u1)

;; status enum
(define-constant STATUS-REQUESTED u0)
(define-constant STATUS-FUNDED    u1)
(define-constant STATUS-COMPLETED u2)
(define-constant STATUS-PAID      u3)
(define-constant STATUS-CANCELED  u4)
(define-constant STATUS-REFUNDED  u5)

;; strings (type widths use literals in Clarity)

;; fees
(define-constant BPS-DENOM u10000)
(define-constant DEFAULT-FEE-BPS u0) ;; start at 0%

;; timing
(define-constant DEFAULT-APPROVAL-WINDOW u144) ;; blocks until suggested approval window

;; errors (use small consistent namespace)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND      (err u404))
(define-constant ERR-BAD-STATE      (err u410))
(define-constant ERR-INVALID-ARG    (err u422))
(define-constant ERR-TRANSFER       (err u470))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Data variables & maps
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; owner (optional, can be set post-deploy)
(define-data-var owner (optional principal) none)

(define-data-var fee-bps uint DEFAULT-FEE-BPS)
(define-data-var next-id uint u1)

;; provider registry
(define-map providers
  { who: principal }
  { name: (string-ascii 64), active: bool }
)

;; patient registry (optional, for bookkeeping)
(define-map patients
  { who: principal }
  { active: bool }
)

;; consultations by id
(define-map consultations
  { id: uint }
  {
    patient: principal,
    provider: principal,
    price-ustx: uint,
    deposit-ustx: uint,
    created-at: uint,
    approval-deadline: uint,
    status: uint,
    notes: (string-ascii 200)
  }
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Utilities (private)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-private (is-owner (who principal))
  (let ((o (var-get owner)))
    (match o owner-prin (is-eq who owner-prin) false)
  )
)

(define-read-only (get-contract-principal)
  (as-contract tx-sender)
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Provider & patient registry
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-public (register-provider (name (string-ascii 64)))
  (begin
    (map-set providers { who: tx-sender } { name: name, active: true })
    (ok true)
  )
)

(define-public (set-provider-active (active bool))
  (let ((found (map-get? providers { who: tx-sender })))
    (unwrap! (if (is-some found) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! found ERR-NOT-FOUND)))
      (map-set providers { who: tx-sender } { name: (get name rec), active: active })
      (ok true)
    )
  )
)

(define-public (register-patient)
  (begin
    (map-set patients { who: tx-sender } { active: true })
    (ok true)
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Consultation lifecycle
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-public (request-consultation (provider principal) (price-ustx uint) (notes (string-ascii 200)))
  (let (
        (prov (map-get? providers { who: provider }))
        (id (var-get next-id))
      )
    (unwrap! (if (> price-ustx u0) (ok true) ERR-INVALID-ARG) ERR-INVALID-ARG)
    (unwrap! (if (is-some prov) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((p (unwrap! prov ERR-NOT-FOUND)))
      (unwrap! (if (get active p) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (map-set consultations { id: id }
        {
          patient: tx-sender,
          provider: provider,
          price-ustx: price-ustx,
          deposit-ustx: u0,
          created-at: u0,
          approval-deadline: u0,
          status: STATUS-REQUESTED,
          notes: notes
        })
      (var-set next-id (+ id u1))
      (ok id)
    )
  )
)

(define-public (fund-consultation (id uint) (amount uint))
  (let ((c (map-get? consultations { id: id })))
    (unwrap! (if (is-some c) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! c ERR-NOT-FOUND)))
      (unwrap! (if (is-eq (get patient rec) tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
      (unwrap! (if (is-eq (get status rec) STATUS-REQUESTED) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (unwrap! (if (and (> amount u0) (is-eq amount (get price-ustx rec))) (ok true) ERR-INVALID-ARG) ERR-INVALID-ARG)
      ;; move funds from patient to contract escrow
      (unwrap! (stx-transfer? amount tx-sender (get-contract-principal)) ERR-TRANSFER)
      (map-set consultations { id: id }
        {
          patient: (get patient rec),
          provider: (get provider rec),
          price-ustx: (get price-ustx rec),
          deposit-ustx: amount,
          created-at: (get created-at rec),
          approval-deadline: (get approval-deadline rec),
          status: STATUS-FUNDED,
          notes: (get notes rec)
        }
      )
      (ok true)
    )
  )
)

(define-public (provider-mark-complete (id uint))
  (let ((c (map-get? consultations { id: id })))
    (unwrap! (if (is-some c) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! c ERR-NOT-FOUND)))
      (unwrap! (if (is-eq (get provider rec) tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
      (unwrap! (if (is-eq (get status rec) STATUS-FUNDED) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (map-set consultations { id: id }
        {
          patient: (get patient rec),
          provider: (get provider rec),
          price-ustx: (get price-ustx rec),
          deposit-ustx: (get deposit-ustx rec),
          created-at: (get created-at rec),
          approval-deadline: DEFAULT-APPROVAL-WINDOW,
          status: STATUS-COMPLETED,
          notes: (get notes rec)
        }
      )
      (ok true)
    )
  )
)

(define-private (payout-internal (to principal) (amount uint))
  (as-contract (stx-transfer? amount (get-contract-principal) to))
)

(define-public (patient-approve (id uint))
  (let ((c (map-get? consultations { id: id })))
    (unwrap! (if (is-some c) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! c ERR-NOT-FOUND)))
      (unwrap! (if (is-eq (get patient rec) tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
      (unwrap! (if (is-eq (get status rec) STATUS-COMPLETED) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (let ((amount (get deposit-ustx rec))
            (bps (var-get fee-bps)))
        (let ((fee (/ (* amount bps) BPS-DENOM))
              (to-provider (- amount (/ (* amount bps) BPS-DENOM))))
          ;; send fee to owner if > 0 and owner is set
          (let ((o (var-get owner)))
            (if (and (> fee u0) (is-some o))
                (unwrap! (payout-internal (unwrap! o ERR-NOT-FOUND) fee) ERR-TRANSFER)
                true))
          ;; send remaining to provider
          (unwrap! (payout-internal (get provider rec) to-provider) ERR-TRANSFER)
          ;; finalize state
          (map-set consultations { id: id }
            {
              patient: (get patient rec),
              provider: (get provider rec),
              price-ustx: (get price-ustx rec),
              deposit-ustx: u0,
              created-at: (get created-at rec),
              approval-deadline: (get approval-deadline rec),
              status: STATUS-PAID,
              notes: (get notes rec)
            }
          )
          (ok true)
        )
      )
    )
  )
)

(define-public (refund (id uint))
  (let ((c (map-get? consultations { id: id })))
    (unwrap! (if (is-some c) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! c ERR-NOT-FOUND)))
      (unwrap! (if (is-eq (get patient rec) tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
      (unwrap! (if (is-eq (get status rec) STATUS-FUNDED) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (let ((amount (get deposit-ustx rec)))
        (unwrap! (payout-internal (get patient rec) amount) ERR-TRANSFER)
        (map-set consultations { id: id }
          {
            patient: (get patient rec),
            provider: (get provider rec),
            price-ustx: (get price-ustx rec),
            deposit-ustx: u0,
            created-at: (get created-at rec),
            approval-deadline: (get approval-deadline rec),
            status: STATUS-REFUNDED,
            notes: (get notes rec)
          }
        )
        (ok true)
      )
    )
  )
)

(define-public (patient-cancel (id uint))
  (let ((c (map-get? consultations { id: id })))
    (unwrap! (if (is-some c) (ok true) ERR-NOT-FOUND) ERR-NOT-FOUND)
    (let ((rec (unwrap! c ERR-NOT-FOUND)))
      (unwrap! (if (is-eq (get patient rec) tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
      (unwrap! (if (is-eq (get status rec) STATUS-REQUESTED) (ok true) ERR-BAD-STATE) ERR-BAD-STATE)
      (map-set consultations { id: id }
        {
          patient: (get patient rec),
          provider: (get provider rec),
          price-ustx: (get price-ustx rec),
          deposit-ustx: (get deposit-ustx rec),
          created-at: (get created-at rec),
          approval-deadline: (get approval-deadline rec),
          status: STATUS-CANCELED,
          notes: (get notes rec)
        }
      )
      (ok true)
    )
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Admin (owner-only)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-public (set-owner (new-owner principal))
  (let ((o (var-get owner)))
    (if (is-some o)
        (begin
          ;; only current owner can reassign
          (unwrap! (if (is-eq tx-sender (unwrap! o ERR-NOT-FOUND)) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
          (var-set owner (some new-owner))
          (ok true)
        )
        (begin
          ;; first-time initialization: anyone can set, recommended to be deployer
          (var-set owner (some new-owner))
          (ok true)
        )
    )
  )
)

(define-public (set-fee-bps (new-bps uint))
  (begin
    (unwrap! (if (is-owner tx-sender) (ok true) ERR-NOT-AUTHORIZED) ERR-NOT-AUTHORIZED)
    (unwrap! (if (<= new-bps BPS-DENOM) (ok true) ERR-INVALID-ARG) ERR-INVALID-ARG)
    (var-set fee-bps new-bps)
    (ok true)
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Read-only helpers
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-read-only (get-next-id)
  (var-get next-id)
)

(define-read-only (get-fee-bps)
  (var-get fee-bps)
)

(define-read-only (get-owner)
  (var-get owner)
)

(define-read-only (get-provider (who principal))
  (default-to { name: "", active: false } (map-get? providers { who: who }))
)

(define-read-only (get-patient (who principal))
  (default-to { active: false } (map-get? patients { who: who }))
)

(define-read-only (get-consultation (id uint))
  (map-get? consultations { id: id })
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Notes
;; - All amounts are in uSTX.
;; - Avoid storing sensitive medical data in-chain; use `notes` for non-sensitive memo only.
;; - No cross-contract calls are used in this implementation.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
