;; medical-supply-monitor
;; Track bandages, medications, expiration dates, and coordinate urgent restocking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-expired (err u204))
(define-constant err-low-stock (err u205))

;; Supply Categories
(define-constant category-bandages "bandages")
(define-constant category-medications "medications")
(define-constant category-equipment "equipment")
(define-constant category-emergency "emergency")

;; Data Variables
(define-data-var supply-counter uint u0)
(define-data-var restock-request-counter uint u0)
(define-data-var low-stock-threshold uint u10)
(define-data-var expiry-warning-blocks uint u4320) ;; ~30 days

;; Data Maps
(define-map supplies
  { supply-id: uint }
  {
    name: (string-ascii 100),
    category: (string-ascii 50),
    description: (string-ascii 200),
    unit: (string-ascii 20),
    min-quantity: uint,
    standard-quantity: uint,
    requires-refrigeration: bool,
    controlled-substance: bool,
    created-at: uint,
    created-by: principal
  }
)

(define-map supply-stock
  { supply-id: uint, location-id: uint }
  {
    current-quantity: uint,
    expiration-date: uint,
    batch-number: (string-ascii 50),
    supplier: (string-ascii 100),
    last-restocked: uint,
    last-checked: uint,
    condition: (string-ascii 20)
  }
)

(define-map restock-requests
  { request-id: uint }
  {
    supply-id: uint,
    location-id: uint,
    requested-quantity: uint,
    priority: (string-ascii 20),
    reason: (string-ascii 200),
    requested-by: principal,
    requested-at: uint,
    status: (string-ascii 20),
    fulfilled-at: (optional uint),
    fulfilled-by: (optional principal)
  }
)

(define-map expiration-alerts
  { alert-id: uint }
  {
    supply-id: uint,
    location-id: uint,
    expiration-date: uint,
    quantity: uint,
    alert-level: (string-ascii 20),
    created-at: uint,
    acknowledged: bool
  }
)

(define-map authorized-restockers
  { restocker: principal }
  { authorized: bool, regions: (list 10 uint) }
)

(define-map supply-usage-log
  { log-id: uint }
  {
    supply-id: uint,
    location-id: uint,
    quantity-used: uint,
    used-by: principal,
    used-at: uint,
    incident-reference: (optional uint)
  }
)

(define-data-var usage-log-counter uint u0)
(define-data-var alert-counter uint u0)

;; Private Functions
(define-private (is-authorized-restocker (caller principal))
  (or (is-eq caller contract-owner)
      (default-to false (get authorized (map-get? authorized-restockers { restocker: caller }))))
)

(define-private (calculate-days-to-expiry (expiration-date uint))
  (if (> expiration-date stacks-block-height)
    (/ (- expiration-date stacks-block-height) u144) ;; ~144 blocks per day
    u0
  )
)

;; Public Functions - Supply Management
(define-public (register-supply
  (name (string-ascii 100))
  (category (string-ascii 50))
  (description (string-ascii 200))
  (unit (string-ascii 20))
  (min-quantity uint)
  (standard-quantity uint)
  (requires-refrigeration bool)
  (controlled-substance bool)
)
  (let
    ((new-id (+ (var-get supply-counter) u1)))
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (>= standard-quantity min-quantity) err-invalid-input)
    
    (map-set supplies
      { supply-id: new-id }
      {
        name: name,
        category: category,
        description: description,
        unit: unit,
        min-quantity: min-quantity,
        standard-quantity: standard-quantity,
        requires-refrigeration: requires-refrigeration,
        controlled-substance: controlled-substance,
        created-at: stacks-block-height,
        created-by: tx-sender
      }
    )
    (var-set supply-counter new-id)
    (ok new-id)
  )
)

(define-public (update-stock
  (supply-id uint)
  (location-id uint)
  (quantity uint)
  (expiration-date uint)
  (batch-number (string-ascii 50))
  (supplier (string-ascii 100))
  (condition (string-ascii 20))
)
  (let ((supply (unwrap! (map-get? supplies { supply-id: supply-id }) err-not-found)))
    (asserts! (is-authorized-restocker tx-sender) err-unauthorized)
    (asserts! (> expiration-date stacks-block-height) err-expired)
    
    (map-set supply-stock
      { supply-id: supply-id, location-id: location-id }
      {
        current-quantity: quantity,
        expiration-date: expiration-date,
        batch-number: batch-number,
        supplier: supplier,
        last-restocked: stacks-block-height,
        last-checked: stacks-block-height,
        condition: condition
      }
    )
    
    ;; Check if expiration is near
    (if (< (- expiration-date stacks-block-height) (var-get expiry-warning-blocks))
      (begin (unwrap! (create-expiration-alert supply-id location-id expiration-date quantity "warning") err-invalid-input) true)
      true
    )
    (ok true)
  )
)

(define-public (record-usage
  (supply-id uint)
  (location-id uint)
  (quantity-used uint)
  (incident-reference (optional uint))
)
  (let
    (
      (stock (unwrap! (map-get? supply-stock { supply-id: supply-id, location-id: location-id }) err-not-found))
      (new-quantity (- (get current-quantity stock) quantity-used))
      (log-id (+ (var-get usage-log-counter) u1))
      (supply (unwrap! (map-get? supplies { supply-id: supply-id }) err-not-found))
    )
    (asserts! (>= (get current-quantity stock) quantity-used) err-low-stock)
    
    ;; Update stock quantity
    (map-set supply-stock
      { supply-id: supply-id, location-id: location-id }
      (merge stock {
        current-quantity: new-quantity,
        last-checked: stacks-block-height
      })
    )
    
    ;; Log usage
    (map-set supply-usage-log
      { log-id: log-id }
      {
        supply-id: supply-id,
        location-id: location-id,
        quantity-used: quantity-used,
        used-by: tx-sender,
        used-at: stacks-block-height,
        incident-reference: incident-reference
      }
    )
    (var-set usage-log-counter log-id)
    
    ;; Check if restock needed
    (if (< new-quantity (get min-quantity supply))
      (begin (unwrap! (create-restock-request supply-id location-id (get standard-quantity supply) "high" "Below minimum quantity") err-invalid-input) true)
      true
    )
    (ok log-id)
  )
)

(define-public (create-restock-request
  (supply-id uint)
  (location-id uint)
  (quantity uint)
  (priority (string-ascii 20))
  (reason (string-ascii 200))
)
  (let
    (
      (request-id (+ (var-get restock-request-counter) u1))
      (supply (unwrap! (map-get? supplies { supply-id: supply-id }) err-not-found))
    )
    (asserts! (> quantity u0) err-invalid-input)
    
    (map-set restock-requests
      { request-id: request-id }
      {
        supply-id: supply-id,
        location-id: location-id,
        requested-quantity: quantity,
        priority: priority,
        reason: reason,
        requested-by: tx-sender,
        requested-at: stacks-block-height,
        status: "pending",
        fulfilled-at: none,
        fulfilled-by: none
      }
    )
    (var-set restock-request-counter request-id)
    (ok request-id)
  )
)

(define-public (fulfill-restock-request (request-id uint))
  (let ((request (unwrap! (map-get? restock-requests { request-id: request-id }) err-not-found)))
    (asserts! (is-authorized-restocker tx-sender) err-unauthorized)
    (asserts! (is-eq (get status request) "pending") err-invalid-input)
    
    (map-set restock-requests
      { request-id: request-id }
      (merge request {
        status: "fulfilled",
        fulfilled-at: (some stacks-block-height),
        fulfilled-by: (some tx-sender)
      })
    )
    (ok true)
  )
)

(define-private (create-expiration-alert
  (supply-id uint)
  (location-id uint)
  (expiration-date uint)
  (quantity uint)
  (alert-level (string-ascii 20))
)
  (let ((alert-id (+ (var-get alert-counter) u1)))
    (map-set expiration-alerts
      { alert-id: alert-id }
      {
        supply-id: supply-id,
        location-id: location-id,
        expiration-date: expiration-date,
        quantity: quantity,
        alert-level: alert-level,
        created-at: stacks-block-height,
        acknowledged: false
      }
    )
    (var-set alert-counter alert-id)
    (ok alert-id)
  )
)

(define-public (acknowledge-alert (alert-id uint))
  (let ((alert (unwrap! (map-get? expiration-alerts { alert-id: alert-id }) err-not-found)))
    (asserts! (is-authorized-restocker tx-sender) err-unauthorized)
    
    (map-set expiration-alerts
      { alert-id: alert-id }
      (merge alert { acknowledged: true })
    )
    (ok true)
  )
)

(define-public (authorize-restocker (restocker principal) (regions (list 10 uint)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-restockers
      { restocker: restocker }
      { authorized: true, regions: regions }
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-supply (supply-id uint))
  (map-get? supplies { supply-id: supply-id })
)

(define-read-only (get-stock (supply-id uint) (location-id uint))
  (map-get? supply-stock { supply-id: supply-id, location-id: location-id })
)

(define-read-only (get-restock-request (request-id uint))
  (map-get? restock-requests { request-id: request-id })
)

(define-read-only (get-alert (alert-id uint))
  (map-get? expiration-alerts { alert-id: alert-id })
)

(define-read-only (get-total-supplies)
  (var-get supply-counter)
)

(define-read-only (get-total-restock-requests)
  (var-get restock-request-counter)
)

(define-read-only (is-stock-low (supply-id uint) (location-id uint))
  (match (map-get? supply-stock { supply-id: supply-id, location-id: location-id })
    stock-data
      (match (map-get? supplies { supply-id: supply-id })
        supply-data (< (get current-quantity stock-data) (get min-quantity supply-data))
        false
      )
    false
  )
)

;; title: medical-supply-monitor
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

