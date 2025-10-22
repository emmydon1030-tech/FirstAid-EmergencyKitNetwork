;; emergency-kit-registry
;; Map first aid stations with supply inventories, AED availability, and emergency contact info

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))

;; Data Variables
(define-data-var station-counter uint u0)

;; Data Maps
(define-map stations
  { station-id: uint }
  {
    name: (string-ascii 100),
    location: (string-ascii 200),
    latitude: int,
    longitude: int,
    has-aed: bool,
    aed-status: (string-ascii 20),
    contact-name: (string-ascii 100),
    contact-phone: (string-ascii 20),
    operational-hours: (string-ascii 100),
    accessibility: (string-ascii 50),
    station-type: (string-ascii 50),
    manager: principal,
    active: bool,
    created-at: uint,
    last-inspection: uint
  }
)

(define-map station-inventory
  { station-id: uint, item-id: uint }
  {
    item-name: (string-ascii 100),
    quantity: uint,
    unit: (string-ascii 20),
    expiration-date: uint,
    category: (string-ascii 50),
    critical: bool,
    last-updated: uint
  }
)

(define-map station-item-counter
  { station-id: uint }
  { count: uint }
)

(define-map station-managers
  { manager: principal, station-id: uint }
  { authorized: bool }
)

;; Private Functions
(define-private (is-station-manager (station-id uint) (caller principal))
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) false)))
    (or (is-eq caller contract-owner)
        (is-eq caller (get manager station))
        (default-to false (get authorized (map-get? station-managers { manager: caller, station-id: station-id }))))
  )
)

;; Public Functions - Station Management
(define-public (register-station
  (name (string-ascii 100))
  (location (string-ascii 200))
  (latitude int)
  (longitude int)
  (has-aed bool)
  (aed-status (string-ascii 20))
  (contact-name (string-ascii 100))
  (contact-phone (string-ascii 20))
  (operational-hours (string-ascii 100))
  (accessibility (string-ascii 50))
  (station-type (string-ascii 50))
)
  (let
    (
      (new-id (+ (var-get station-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len location) u0) err-invalid-input)
    
    (map-set stations
      { station-id: new-id }
      {
        name: name,
        location: location,
        latitude: latitude,
        longitude: longitude,
        has-aed: has-aed,
        aed-status: aed-status,
        contact-name: contact-name,
        contact-phone: contact-phone,
        operational-hours: operational-hours,
        accessibility: accessibility,
        station-type: station-type,
        manager: tx-sender,
        active: true,
        created-at: current-block,
        last-inspection: current-block
      }
    )
    
    (map-set station-item-counter { station-id: new-id } { count: u0 })
    (var-set station-counter new-id)
    (ok new-id)
  )
)

(define-public (update-station-info
  (station-id uint)
  (location (string-ascii 200))
  (contact-name (string-ascii 100))
  (contact-phone (string-ascii 20))
  (operational-hours (string-ascii 100))
)
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) err-not-found)))
    (asserts! (is-station-manager station-id tx-sender) err-unauthorized)
    
    (map-set stations
      { station-id: station-id }
      (merge station {
        location: location,
        contact-name: contact-name,
        contact-phone: contact-phone,
        operational-hours: operational-hours
      })
    )
    (ok true)
  )
)

(define-public (update-aed-status (station-id uint) (status (string-ascii 20)))
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) err-not-found)))
    (asserts! (is-station-manager station-id tx-sender) err-unauthorized)
    (asserts! (get has-aed station) err-invalid-input)
    
    (map-set stations
      { station-id: station-id }
      (merge station { aed-status: status })
    )
    (ok true)
  )
)

(define-public (record-inspection (station-id uint))
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) err-not-found)))
    (asserts! (is-station-manager station-id tx-sender) err-unauthorized)
    
    (map-set stations
      { station-id: station-id }
      (merge station { last-inspection: stacks-block-height })
    )
    (ok true)
  )
)

(define-public (toggle-station-active (station-id uint))
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set stations
      { station-id: station-id }
      (merge station { active: (not (get active station)) })
    )
    (ok true)
  )
)

;; Public Functions - Inventory Management
(define-public (add-inventory-item
  (station-id uint)
  (item-name (string-ascii 100))
  (quantity uint)
  (unit (string-ascii 20))
  (expiration-date uint)
  (category (string-ascii 50))
  (critical bool)
)
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
      (counter-data (unwrap! (map-get? station-item-counter { station-id: station-id }) err-not-found))
      (new-item-id (+ (get count counter-data) u1))
    )
    (asserts! (is-station-manager station-id tx-sender) err-unauthorized)
    (asserts! (> (len item-name) u0) err-invalid-input)
    (asserts! (> quantity u0) err-invalid-input)
    
    (map-set station-inventory
      { station-id: station-id, item-id: new-item-id }
      {
        item-name: item-name,
        quantity: quantity,
        unit: unit,
        expiration-date: expiration-date,
        category: category,
        critical: critical,
        last-updated: stacks-block-height
      }
    )
    
    (map-set station-item-counter
      { station-id: station-id }
      { count: new-item-id }
    )
    (ok new-item-id)
  )
)

(define-public (update-inventory-quantity (station-id uint) (item-id uint) (new-quantity uint))
  (let ((item (unwrap! (map-get? station-inventory { station-id: station-id, item-id: item-id }) err-not-found)))
    (asserts! (is-station-manager station-id tx-sender) err-unauthorized)
    
    (map-set station-inventory
      { station-id: station-id, item-id: item-id }
      (merge item {
        quantity: new-quantity,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (authorize-manager (station-id uint) (manager principal))
  (let ((station (unwrap! (map-get? stations { station-id: station-id }) err-not-found)))
    (asserts! (is-eq tx-sender (get manager station)) err-unauthorized)
    
    (map-set station-managers
      { manager: manager, station-id: station-id }
      { authorized: true }
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-station (station-id uint))
  (map-get? stations { station-id: station-id })
)

(define-read-only (get-inventory-item (station-id uint) (item-id uint))
  (map-get? station-inventory { station-id: station-id, item-id: item-id })
)

(define-read-only (get-total-stations)
  (var-get station-counter)
)

(define-read-only (get-item-count (station-id uint))
  (default-to { count: u0 } (map-get? station-item-counter { station-id: station-id }))
)

(define-read-only (is-authorized-manager (station-id uint) (manager principal))
  (is-station-manager station-id manager)
)

;; title: emergency-kit-registry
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

