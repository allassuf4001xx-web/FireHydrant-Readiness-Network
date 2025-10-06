;; Hydrant Infrastructure Registry Contract
;; Comprehensive database for fire hydrant locations, specifications, and maintenance records

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-HYDRANT-NOT-FOUND (err u101))
(define-constant ERR-HYDRANT-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-COORDINATES (err u103))
(define-constant ERR-INVALID-PRESSURE-RATING (err u104))
(define-constant ERR-INVALID-STATUS (err u105))

;; Contract owner and authorized personnel
(define-data-var contract-owner principal tx-sender)
(define-map authorized-personnel principal bool)

;; Data structures for hydrant information
(define-map hydrants
  { hydrant-id: uint }
  {
    latitude: int,
    longitude: int,
    installation-date: uint,
    last-inspection-date: uint,
    next-inspection-due: uint,
    pressure-rating: uint,
    flow-capacity: uint,
    hydrant-type: (string-ascii 20),
    accessibility-status: (string-ascii 10),
    maintenance-priority: uint,
    emergency-contact: principal,
    notes: (string-ascii 200),
    is-active: bool
  }
)

;; Inspection history tracking
(define-map inspection-records
  { hydrant-id: uint, inspection-id: uint }
  {
    inspector: principal,
    inspection-date: uint,
    pressure-test-result: uint,
    flow-test-result: uint,
    visual-condition: (string-ascii 50),
    accessibility-check: bool,
    maintenance-required: bool,
    repair-notes: (string-ascii 300),
    next-inspection-date: uint
  }
)

;; Counters for unique IDs
(define-data-var next-hydrant-id uint u1)
(define-data-var next-inspection-id uint u1)

;; Geographic area mapping for efficient searches
(define-map area-hydrants
  { area-code: (string-ascii 10) }
  { hydrant-list: (list 100 uint) }
)

;; Emergency status tracking
(define-map emergency-status
  { hydrant-id: uint }
  {
    status: (string-ascii 20),
    reported-by: principal,
    report-date: uint,
    issue-description: (string-ascii 500),
    priority-level: uint,
    resolved: bool
  }
)

;; Authorization functions
(define-private (is-authorized (user principal))
  (or 
    (is-eq user (var-get contract-owner))
    (default-to false (map-get? authorized-personnel user))
  )
)

(define-public (add-authorized-personnel (user principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-personnel user true))
  )
)

(define-public (remove-authorized-personnel (user principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (ok (map-delete authorized-personnel user))
  )
)

;; Core hydrant registration function
(define-public (register-hydrant 
  (latitude int)
  (longitude int)
  (pressure-rating uint)
  (flow-capacity uint)
  (hydrant-type (string-ascii 20))
  (area-code (string-ascii 10))
  (emergency-contact principal)
)
  (let (
    (hydrant-id (var-get next-hydrant-id))
    (current-block-height stacks-block-height)
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= latitude (* -90 1000000)) (<= latitude (* 90 1000000))) ERR-INVALID-COORDINATES)
    (asserts! (and (>= longitude (* -180 1000000)) (<= longitude (* 180 1000000))) ERR-INVALID-COORDINATES)
    (asserts! (> pressure-rating u0) ERR-INVALID-PRESSURE-RATING)
    
    ;; Check if hydrant already exists at these coordinates
    (asserts! (is-none (get-hydrant-by-coordinates latitude longitude)) ERR-HYDRANT-ALREADY-EXISTS)
    
    ;; Register the hydrant
    (map-set hydrants 
      { hydrant-id: hydrant-id }
      {
        latitude: latitude,
        longitude: longitude,
        installation-date: current-block-height,
        last-inspection-date: current-block-height,
        next-inspection-due: (+ current-block-height u8760), ;; Approximately 1 year
        pressure-rating: pressure-rating,
        flow-capacity: flow-capacity,
        hydrant-type: hydrant-type,
        accessibility-status: "accessible",
        maintenance-priority: u1,
        emergency-contact: emergency-contact,
        notes: "",
        is-active: true
      }
    )
    
    ;; Add to area mapping
    (add-hydrant-to-area hydrant-id area-code)
    
    ;; Increment counter
    (var-set next-hydrant-id (+ hydrant-id u1))
    (ok hydrant-id)
  )
)

;; Helper function to add hydrant to area mapping
(define-private (add-hydrant-to-area (hydrant-id uint) (area-code (string-ascii 10)))
  (let (
    (current-list (default-to (list) (get hydrant-list (map-get? area-hydrants { area-code: area-code }))))
    (updated-list (unwrap-panic (as-max-len? (append current-list hydrant-id) u100)))
  )
    (map-set area-hydrants { area-code: area-code } { hydrant-list: updated-list })
  )
)

;; Update inspection record
(define-public (update-inspection
  (hydrant-id uint)
  (pressure-test-result uint)
  (flow-test-result uint)
  (visual-condition (string-ascii 50))
  (accessibility-check bool)
  (maintenance-required bool)
  (repair-notes (string-ascii 300))
)
  (let (
    (inspection-id (var-get next-inspection-id))
    (current-block-height stacks-block-height)
    (hydrant-data (unwrap! (map-get? hydrants { hydrant-id: hydrant-id }) ERR-HYDRANT-NOT-FOUND))
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Record the inspection
    (map-set inspection-records
      { hydrant-id: hydrant-id, inspection-id: inspection-id }
      {
        inspector: tx-sender,
        inspection-date: current-block-height,
        pressure-test-result: pressure-test-result,
        flow-test-result: flow-test-result,
        visual-condition: visual-condition,
        accessibility-check: accessibility-check,
        maintenance-required: maintenance-required,
        repair-notes: repair-notes,
        next-inspection-date: (+ current-block-height u8760)
      }
    )
    
    ;; Update hydrant record
    (map-set hydrants { hydrant-id: hydrant-id }
      (merge hydrant-data {
        last-inspection-date: current-block-height,
        next-inspection-due: (+ current-block-height u8760),
        maintenance-priority: (if maintenance-required u3 u1)
      })
    )
    
    (var-set next-inspection-id (+ inspection-id u1))
    (ok inspection-id)
  )
)

;; Set accessibility status
(define-public (set-accessibility-status (hydrant-id uint) (status (string-ascii 10)))
  (let (
    (hydrant-data (unwrap! (map-get? hydrants { hydrant-id: hydrant-id }) ERR-HYDRANT-NOT-FOUND))
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq status "accessible") 
                  (is-eq status "blocked") 
                  (is-eq status "maintenance")) ERR-INVALID-STATUS)
    
    (map-set hydrants { hydrant-id: hydrant-id }
      (merge hydrant-data { accessibility-status: status })
    )
    (ok true)
  )
)

;; Report emergency issue
(define-public (report-emergency-issue
  (hydrant-id uint)
  (issue-description (string-ascii 500))
  (priority-level uint)
)
  (begin
    (asserts! (is-some (map-get? hydrants { hydrant-id: hydrant-id })) ERR-HYDRANT-NOT-FOUND)
    (asserts! (<= priority-level u5) (err u106)) ;; Priority 1-5
    
    (map-set emergency-status { hydrant-id: hydrant-id }
      {
        status: "reported",
        reported-by: tx-sender,
        report-date: stacks-block-height,
        issue-description: issue-description,
        priority-level: priority-level,
        resolved: false
      }
    )
    (ok true)
  )
)

;; Read-only functions for data retrieval
(define-read-only (get-hydrant-info (hydrant-id uint))
  (map-get? hydrants { hydrant-id: hydrant-id })
)

(define-read-only (get-inspection-record (hydrant-id uint) (inspection-id uint))
  (map-get? inspection-records { hydrant-id: hydrant-id, inspection-id: inspection-id })
)

(define-read-only (get-hydrants-in-area (area-code (string-ascii 10)))
  (map-get? area-hydrants { area-code: area-code })
)

(define-read-only (get-emergency-status (hydrant-id uint))
  (map-get? emergency-status { hydrant-id: hydrant-id })
)

(define-read-only (get-hydrant-by-coordinates (latitude int) (longitude int))
  (let (
    (search-result (map-get? hydrants { hydrant-id: u1 })) ;; Placeholder logic
  )
    none ;; This would need complex coordinate matching in production
  )
)

;; Get hydrants due for inspection
(define-read-only (get-inspection-due-count)
  (let (
    (current-block stacks-block-height)
  )
    ;; This would iterate through all hydrants in a real implementation
    u0
  )
)

;; Maintenance functions
(define-public (deactivate-hydrant (hydrant-id uint) (reason (string-ascii 100)))
  (let (
    (hydrant-data (unwrap! (map-get? hydrants { hydrant-id: hydrant-id }) ERR-HYDRANT-NOT-FOUND))
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set hydrants { hydrant-id: hydrant-id }
      (merge hydrant-data { 
        is-active: false,
        notes: reason
      })
    )
    (ok true)
  )
)

(define-public (update-hydrant-notes (hydrant-id uint) (notes (string-ascii 200)))
  (let (
    (hydrant-data (unwrap! (map-get? hydrants { hydrant-id: hydrant-id }) ERR-HYDRANT-NOT-FOUND))
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set hydrants { hydrant-id: hydrant-id }
      (merge hydrant-data { notes: notes })
    )
    (ok true)
  )
)

;; title: hydrant-infrastructure-registry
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

