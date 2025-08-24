;; Delivery Logistics Contract
;; Manages delivery locations, transportation, and tracking

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-LOCATION-NOT-FOUND (err u401))
(define-constant ERR-INVALID-DELIVERY (err u402))
(define-constant ERR-DELIVERY-NOT-FOUND (err u403))
(define-constant ERR-ALREADY-DELIVERED (err u404))

;; Data Variables
(define-data-var location-counter uint u0)
(define-data-var delivery-counter uint u0)

;; Data Maps
(define-map delivery-locations
  { location-id: uint }
  {
    name: (string-ascii 50),
    address: (string-ascii 100),
    coordinates: (string-ascii 30),
    capacity: uint,
    active: bool,
    operator: principal,
    storage-type: (string-ascii 20)
  })

(define-map authorized-transporters
  { transporter: principal }
  {
    company-name: (string-ascii 50),
    license-number: (string-ascii 20),
    active: bool,
    delivery-count: uint
  })

(define-map delivery-schedules
  { delivery-id: uint }
  {
    contract-id: uint,
    from-location: uint,
    to-location: uint,
    transporter: principal,
    scheduled-date: uint,
    actual-delivery-date: (optional uint),
    status: (string-ascii 20),
    tracking-number: (string-ascii 30),
    quantity: uint,
    commodity: (string-ascii 10)
  })

(define-map delivery-confirmations
  { delivery-id: uint }
  {
    confirmed-by: principal,
    confirmation-date: uint,
    quantity-received: uint,
    condition-notes: (string-ascii 200),
    signature-hash: (string-ascii 64)
  })

;; Location Management
(define-public (register-location
  (name (string-ascii 50))
  (address (string-ascii 100))
  (coordinates (string-ascii 30))
  (capacity uint)
  (storage-type (string-ascii 20)))
  (let ((location-id (+ (var-get location-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set delivery-locations
      { location-id: location-id }
      {
        name: name,
        address: address,
        coordinates: coordinates,
        capacity: capacity,
        active: true,
        operator: tx-sender,
        storage-type: storage-type
      })
    (var-set location-counter location-id)
    (ok location-id)))

(define-public (update-location-status (location-id uint) (active bool))
  (let ((location-data (map-get? delivery-locations { location-id: location-id })))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-some location-data) ERR-LOCATION-NOT-FOUND)
    (map-set delivery-locations
      { location-id: location-id }
      (merge (unwrap-panic location-data) { active: active }))
    (ok true)))

;; Transporter Management
(define-public (authorize-transporter
  (transporter principal)
  (company-name (string-ascii 50))
  (license-number (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-transporters
      { transporter: transporter }
      {
        company-name: company-name,
        license-number: license-number,
        active: true,
        delivery-count: u0
      })
    (ok true)))

(define-public (revoke-transporter (transporter principal))
  (let ((transporter-data (map-get? authorized-transporters { transporter: transporter })))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-some transporter-data) ERR-NOT-AUTHORIZED)
    (map-set authorized-transporters
      { transporter: transporter }
      (merge (unwrap-panic transporter-data) { active: false }))
    (ok true)))

;; Delivery Scheduling
(define-public (schedule-delivery
  (contract-id uint)
  (from-location uint)
  (to-location uint)
  (transporter principal)
  (scheduled-date uint)
  (quantity uint)
  (commodity (string-ascii 10))
  (tracking-number (string-ascii 30)))
  (let ((delivery-id (+ (var-get delivery-counter) u1))
        (from-loc (map-get? delivery-locations { location-id: from-location }))
        (to-loc (map-get? delivery-locations { location-id: to-location }))
        (transporter-data (map-get? authorized-transporters { transporter: transporter })))

    ;; Validate inputs
    (asserts! (is-some from-loc) ERR-LOCATION-NOT-FOUND)
    (asserts! (is-some to-loc) ERR-LOCATION-NOT-FOUND)
    (asserts! (is-some transporter-data) ERR-NOT-AUTHORIZED)
    (asserts! (get active (unwrap-panic from-loc)) ERR-LOCATION-NOT-FOUND)
    (asserts! (get active (unwrap-panic to-loc)) ERR-LOCATION-NOT-FOUND)
    (asserts! (get active (unwrap-panic transporter-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-DELIVERY)
    (asserts! (> scheduled-date block-height) ERR-INVALID-DELIVERY)

    ;; Create delivery schedule
    (map-set delivery-schedules
      { delivery-id: delivery-id }
      {
        contract-id: contract-id,
        from-location: from-location,
        to-location: to-location,
        transporter: transporter,
        scheduled-date: scheduled-date,
        actual-delivery-date: none,
        status: "SCHEDULED",
        tracking-number: tracking-number,
        quantity: quantity,
        commodity: commodity
      })

    ;; Update counter
    (var-set delivery-counter delivery-id)

    (ok delivery-id)))

;; Delivery Tracking
(define-public (update-delivery-status
  (delivery-id uint)
  (status (string-ascii 20)))
  (let ((delivery-data (map-get? delivery-schedules { delivery-id: delivery-id })))
    (asserts! (is-some delivery-data) ERR-DELIVERY-NOT-FOUND)
    (let ((delivery (unwrap-panic delivery-data)))
      (asserts! (is-eq tx-sender (get transporter delivery)) ERR-NOT-AUTHORIZED)
      (map-set delivery-schedules
        { delivery-id: delivery-id }
        (merge delivery { status: status }))
      (ok true))))

;; Delivery Confirmation
(define-public (confirm-delivery
  (delivery-id uint)
  (quantity-received uint)
  (condition-notes (string-ascii 200))
  (signature-hash (string-ascii 64)))
  (let ((delivery-data (map-get? delivery-schedules { delivery-id: delivery-id })))
    (asserts! (is-some delivery-data) ERR-DELIVERY-NOT-FOUND)
    (let ((delivery (unwrap-panic delivery-data)))
      (asserts! (is-eq (get status delivery) "IN_TRANSIT") ERR-INVALID-DELIVERY)
      (asserts! (is-none (map-get? delivery-confirmations { delivery-id: delivery-id })) ERR-ALREADY-DELIVERED)

      ;; Record confirmation
      (map-set delivery-confirmations
        { delivery-id: delivery-id }
        {
          confirmed-by: tx-sender,
          confirmation-date: block-height,
          quantity-received: quantity-received,
          condition-notes: condition-notes,
          signature-hash: signature-hash
        })

      ;; Update delivery status
      (map-set delivery-schedules
        { delivery-id: delivery-id }
        (merge delivery {
          status: "DELIVERED",
          actual-delivery-date: (some block-height)
        }))

      ;; Update transporter stats
      (let ((transporter-data (map-get? authorized-transporters { transporter: (get transporter delivery) })))
        (if (is-some transporter-data)
          (map-set authorized-transporters
            { transporter: (get transporter delivery) }
            (merge (unwrap-panic transporter-data)
                   { delivery-count: (+ (get delivery-count (unwrap-panic transporter-data)) u1) }))
          true))

      (ok true))))

;; Query Functions
(define-read-only (get-location (location-id uint))
  (map-get? delivery-locations { location-id: location-id }))

(define-read-only (get-transporter (transporter principal))
  (map-get? authorized-transporters { transporter: transporter }))

(define-read-only (get-delivery (delivery-id uint))
  (map-get? delivery-schedules { delivery-id: delivery-id }))

(define-read-only (get-delivery-confirmation (delivery-id uint))
  (map-get? delivery-confirmations { delivery-id: delivery-id }))

(define-read-only (get-location-count)
  (var-get location-counter))

(define-read-only (get-delivery-count)
  (var-get delivery-counter))
