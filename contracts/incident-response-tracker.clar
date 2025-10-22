;; incident-response-tracker
;; Log emergency uses, response times, and coordinate with local medical services

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-invalid-input (err u302))
(define-constant err-unauthorized (err u303))
(define-constant err-already-closed (err u304))

;; Incident Types
(define-constant incident-minor "minor")
(define-constant incident-moderate "moderate")
(define-constant incident-severe "severe")
(define-constant incident-critical "critical")

;; Response Status
(define-constant status-reported "reported")
(define-constant status-responding "responding")
(define-constant status-on-scene "on-scene")
(define-constant status-resolved "resolved")
(define-constant status-transferred "transferred")

;; Data Variables
(define-data-var incident-counter uint u0)
(define-data-var responder-counter uint u0)
(define-data-var response-note-counter uint u0)

;; Data Maps
(define-map incidents
  { incident-id: uint }
  {
    location-id: uint,
    incident-type: (string-ascii 50),
    severity: (string-ascii 20),
    description: (string-ascii 300),
    reported-by: principal,
    reported-at: uint,
    response-started-at: (optional uint),
    resolved-at: (optional uint),
    status: (string-ascii 20),
    patient-count: uint,
    aed-used: bool,
    transferred-to-hospital: bool,
    hospital-name: (optional (string-ascii 100))
  }
)

(define-map incident-responders
  { incident-id: uint, responder-id: uint }
  {
    responder: principal,
    role: (string-ascii 50),
    arrived-at: uint,
    departed-at: (optional uint),
    certified-level: (string-ascii 50)
  }
)

(define-map responder-incident-count
  { incident-id: uint }
  { count: uint }
)

(define-map incident-supplies-used
  { incident-id: uint, supply-entry-id: uint }
  {
    supply-name: (string-ascii 100),
    quantity-used: uint,
    supply-id: (optional uint)
  }
)

(define-map supply-usage-count
  { incident-id: uint }
  { count: uint }
)

(define-map response-notes
  { note-id: uint }
  {
    incident-id: uint,
    author: principal,
    note: (string-ascii 500),
    timestamp: uint,
    note-type: (string-ascii 50)
  }
)

(define-map authorized-responders
  { responder: principal }
  {
    authorized: bool,
    certification: (string-ascii 100),
    cert-expiry: uint,
    region: uint
  }
)

(define-map response-time-stats
  { location-id: uint }
  {
    total-incidents: uint,
    total-response-time: uint,
    fastest-response: uint,
    slowest-response: uint
  }
)

;; Private Functions
(define-private (is-authorized-responder (caller principal))
  (or (is-eq caller contract-owner)
      (match (map-get? authorized-responders { responder: caller })
        responder-data (and (get authorized responder-data) (> (get cert-expiry responder-data) stacks-block-height))
        false
      )
  )
)

(define-private (calculate-response-time (reported-at uint) (response-started-at uint))
  (if (>= response-started-at reported-at)
    (- response-started-at reported-at)
    u0
  )
)

;; Public Functions - Incident Management
(define-public (report-incident
  (location-id uint)
  (incident-type (string-ascii 50))
  (severity (string-ascii 20))
  (description (string-ascii 300))
  (patient-count uint)
)
  (let
    ((new-id (+ (var-get incident-counter) u1)))
    (asserts! (> (len incident-type) u0) err-invalid-input)
    (asserts! (> patient-count u0) err-invalid-input)
    
    (map-set incidents
      { incident-id: new-id }
      {
        location-id: location-id,
        incident-type: incident-type,
        severity: severity,
        description: description,
        reported-by: tx-sender,
        reported-at: stacks-block-height,
        response-started-at: none,
        resolved-at: none,
        status: status-reported,
        patient-count: patient-count,
        aed-used: false,
        transferred-to-hospital: false,
        hospital-name: none
      }
    )
    
    (map-set responder-incident-count { incident-id: new-id } { count: u0 })
    (map-set supply-usage-count { incident-id: new-id } { count: u0 })
    (var-set incident-counter new-id)
    (ok new-id)
  )
)

(define-public (start-response (incident-id uint))
  (let ((incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found)))
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    (asserts! (is-eq (get status incident) status-reported) err-invalid-input)
    
    (map-set incidents
      { incident-id: incident-id }
      (merge incident {
        response-started-at: (some stacks-block-height),
        status: status-responding
      })
    )
    (ok true)
  )
)

(define-public (add-responder
  (incident-id uint)
  (role (string-ascii 50))
  (certified-level (string-ascii 50))
)
  (let
    (
      (incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found))
      (counter (unwrap! (map-get? responder-incident-count { incident-id: incident-id }) err-not-found))
      (new-responder-id (+ (get count counter) u1))
    )
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    
    (map-set incident-responders
      { incident-id: incident-id, responder-id: new-responder-id }
      {
        responder: tx-sender,
        role: role,
        arrived-at: stacks-block-height,
        departed-at: none,
        certified-level: certified-level
      }
    )
    
    (map-set responder-incident-count
      { incident-id: incident-id }
      { count: new-responder-id }
    )
    
    ;; Update incident status to on-scene
    (map-set incidents
      { incident-id: incident-id }
      (merge incident { status: status-on-scene })
    )
    (ok new-responder-id)
  )
)

(define-public (record-supply-usage
  (incident-id uint)
  (supply-name (string-ascii 100))
  (quantity-used uint)
  (supply-id (optional uint))
)
  (let
    (
      (incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found))
      (counter (unwrap! (map-get? supply-usage-count { incident-id: incident-id }) err-not-found))
      (new-entry-id (+ (get count counter) u1))
    )
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    (asserts! (> quantity-used u0) err-invalid-input)
    
    (map-set incident-supplies-used
      { incident-id: incident-id, supply-entry-id: new-entry-id }
      {
        supply-name: supply-name,
        quantity-used: quantity-used,
        supply-id: supply-id
      }
    )
    
    (map-set supply-usage-count
      { incident-id: incident-id }
      { count: new-entry-id }
    )
    (ok new-entry-id)
  )
)

(define-public (mark-aed-used (incident-id uint))
  (let ((incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found)))
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    
    (map-set incidents
      { incident-id: incident-id }
      (merge incident { aed-used: true })
    )
    (ok true)
  )
)

(define-public (record-hospital-transfer
  (incident-id uint)
  (hospital-name (string-ascii 100))
)
  (let ((incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found)))
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    
    (map-set incidents
      { incident-id: incident-id }
      (merge incident {
        transferred-to-hospital: true,
        hospital-name: (some hospital-name),
        status: status-transferred
      })
    )
    (ok true)
  )
)

(define-public (resolve-incident (incident-id uint))
  (let ((incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found)))
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    (asserts! (not (is-eq (get status incident) status-resolved)) err-already-closed)
    
    (map-set incidents
      { incident-id: incident-id }
      (merge incident {
        resolved-at: (some stacks-block-height),
        status: status-resolved
      })
    )
    
    ;; Update response time statistics
    (match (get response-started-at incident)
      response-time (unwrap! (update-response-stats (get location-id incident) (calculate-response-time (get reported-at incident) response-time)) err-invalid-input)
      true
    )
    (ok true)
  )
)

(define-public (add-response-note
  (incident-id uint)
  (note (string-ascii 500))
  (note-type (string-ascii 50))
)
  (let
    (
      (incident (unwrap! (map-get? incidents { incident-id: incident-id }) err-not-found))
      (note-id (+ (var-get response-note-counter) u1))
    )
    (asserts! (is-authorized-responder tx-sender) err-unauthorized)
    (asserts! (> (len note) u0) err-invalid-input)
    
    (map-set response-notes
      { note-id: note-id }
      {
        incident-id: incident-id,
        author: tx-sender,
        note: note,
        timestamp: stacks-block-height,
        note-type: note-type
      }
    )
    (var-set response-note-counter note-id)
    (ok note-id)
  )
)

(define-private (update-response-stats (location-id uint) (response-time uint))
  (let
    ((current-stats (default-to
      { total-incidents: u0, total-response-time: u0, fastest-response: u999999, slowest-response: u0 }
      (map-get? response-time-stats { location-id: location-id })
    )))
    (map-set response-time-stats
      { location-id: location-id }
      {
        total-incidents: (+ (get total-incidents current-stats) u1),
        total-response-time: (+ (get total-response-time current-stats) response-time),
        fastest-response: (if (< response-time (get fastest-response current-stats)) response-time (get fastest-response current-stats)),
        slowest-response: (if (> response-time (get slowest-response current-stats)) response-time (get slowest-response current-stats))
      }
    )
    (ok true)
  )
)

(define-public (authorize-responder
  (responder principal)
  (certification (string-ascii 100))
  (cert-expiry uint)
  (region uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> cert-expiry stacks-block-height) err-invalid-input)
    
    (map-set authorized-responders
      { responder: responder }
      {
        authorized: true,
        certification: certification,
        cert-expiry: cert-expiry,
        region: region
      }
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-incident (incident-id uint))
  (map-get? incidents { incident-id: incident-id })
)

(define-read-only (get-responder (incident-id uint) (responder-id uint))
  (map-get? incident-responders { incident-id: incident-id, responder-id: responder-id })
)

(define-read-only (get-supply-usage (incident-id uint) (supply-entry-id uint))
  (map-get? incident-supplies-used { incident-id: incident-id, supply-entry-id: supply-entry-id })
)

(define-read-only (get-response-note (note-id uint))
  (map-get? response-notes { note-id: note-id })
)

(define-read-only (get-total-incidents)
  (var-get incident-counter)
)

(define-read-only (get-location-stats (location-id uint))
  (map-get? response-time-stats { location-id: location-id })
)

(define-read-only (get-average-response-time (location-id uint))
  (match (map-get? response-time-stats { location-id: location-id })
    stats
      (if (> (get total-incidents stats) u0)
        (some (/ (get total-response-time stats) (get total-incidents stats)))
        none
      )
    none
  )
)

(define-read-only (is-responder-authorized (responder principal))
  (is-authorized-responder responder)
)

;; title: incident-response-tracker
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

