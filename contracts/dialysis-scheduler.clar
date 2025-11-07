;; title: dialysis-scheduler
;; version: 1.0.0
;; summary: Dialysis treatment scheduling platform for kidney care facilities
;; description: Smart contract managing dialysis appointments, patient rotations, transportation 
;; coordination, treatment adherence tracking, and outcome monitoring for ESRD patients

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-capacity-exceeded (err u105))
(define-constant err-scheduling-conflict (err u106))
(define-constant err-invalid-time (err u107))
(define-constant err-not-provider (err u108))

;; Session status
(define-constant status-scheduled u1)
(define-constant status-confirmed u2)
(define-constant status-in-progress u3)
(define-constant status-completed u4)
(define-constant status-missed u5)
(define-constant status-cancelled u6)

;; Transportation status
(define-constant transport-requested u1)
(define-constant transport-scheduled u2)
(define-constant transport-picked-up u3)
(define-constant transport-arrived u4)
(define-constant transport-completed u5)

;; Treatment shifts
(define-constant shift-morning u1)
(define-constant shift-afternoon u2)
(define-constant shift-evening u3)

;; Data Variables
(define-data-var patient-nonce uint u0)
(define-data-var session-nonce uint u0)
(define-data-var facility-nonce uint u0)
(define-data-var transport-nonce uint u0)

;; Data Maps

;; Patient registry
(define-map patients principal 
  {
    registered: bool,
    preferred-shift: uint,
    transportation-needed: bool,
    assigned-facility: uint,
    total-scheduled: uint,
    total-completed: uint,
    total-missed: uint,
    assigned-provider: (optional principal)
  }
)

;; Dialysis facilities
(define-map facilities uint 
  {
    name: (string-ascii 100),
    total-stations: uint,
    morning-capacity: uint,
    afternoon-capacity: uint,
    evening-capacity: uint,
    active: bool
  }
)

;; Treatment sessions
(define-map treatment-sessions uint 
  {
    patient: principal,
    facility-id: uint,
    scheduled-date: uint,
    shift: uint,
    station-number: uint,
    status: uint,
    duration-minutes: uint,
    treatment-notes: (optional (string-ascii 500)),
    completed-at: (optional uint),
    provider: (optional principal)
  }
)

;; Transportation requests
(define-map transportation uint 
  {
    session-id: uint,
    patient: principal,
    pickup-location: (string-ascii 200),
    facility-id: uint,
    scheduled-pickup: uint,
    status: uint,
    provider: (optional principal),
    actual-pickup: (optional uint),
    actual-arrival: (optional uint),
    special-needs: (optional (string-ascii 200))
  }
)

;; Healthcare providers
(define-map providers principal 
  {
    certified: bool,
    specialty: (string-ascii 50),
    total-patients: uint,
    active-patients: uint
  }
)

;; Daily facility capacity tracking
(define-map facility-daily-schedule { facility-id: uint, date: uint, shift: uint } uint)

;; Patient adherence metrics
(define-map patient-adherence principal 
  {
    total-sessions: uint,
    completed-sessions: uint,
    missed-sessions: uint,
    adherence-rate: uint
  }
)

;; Public Functions

;; Register a new dialysis facility
(define-public (register-facility 
    (name (string-ascii 100))
    (total-stations uint)
    (morning-capacity uint)
    (afternoon-capacity uint)
    (evening-capacity uint)
  )
  (let
    (
      (facility-id (+ (var-get facility-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set facilities facility-id
      {
        name: name,
        total-stations: total-stations,
        morning-capacity: morning-capacity,
        afternoon-capacity: afternoon-capacity,
        evening-capacity: evening-capacity,
        active: true
      }
    )
    (var-set facility-nonce facility-id)
    (ok facility-id)
  )
)

;; Register healthcare provider
(define-public (register-provider (provider principal) (specialty (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set providers provider 
      {
        certified: true,
        specialty: specialty,
        total-patients: u0,
        active-patients: u0
      }
    ))
  )
)

;; Register patient for dialysis treatment
(define-public (register-patient 
    (preferred-shift uint)
    (transportation-needed bool)
    (facility-id uint)
  )
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
    )
    (asserts! (get active facility) err-invalid-status)
    (asserts! (and (>= preferred-shift shift-morning) (<= preferred-shift shift-evening)) err-invalid-status)
    (map-set patients tx-sender
      {
        registered: true,
        preferred-shift: preferred-shift,
        transportation-needed: transportation-needed,
        assigned-facility: facility-id,
        total-scheduled: u0,
        total-completed: u0,
        total-missed: u0,
        assigned-provider: none
      }
    )
    (map-set patient-adherence tx-sender
      {
        total-sessions: u0,
        completed-sessions: u0,
        missed-sessions: u0,
        adherence-rate: u100
      }
    )
    (ok true)
  )
)

;; Assign provider to patient
(define-public (assign-provider-to-patient (patient principal) (provider principal))
  (let
    (
      (patient-data (unwrap! (map-get? patients patient) err-not-found))
      (provider-data (unwrap! (map-get? providers provider) err-not-provider))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get certified provider-data) err-not-provider)
    (map-set patients patient
      (merge patient-data { assigned-provider: (some provider) })
    )
    (map-set providers provider
      (merge provider-data {
        active-patients: (+ (get active-patients provider-data) u1)
      })
    )
    (ok true)
  )
)

;; Schedule treatment session
(define-public (schedule-treatment-session 
    (facility-id uint)
    (scheduled-date uint)
    (shift uint)
    (station-number uint)
    (duration-minutes uint)
  )
  (let
    (
      (patient-data (unwrap! (map-get? patients tx-sender) err-not-found))
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
      (session-id (+ (var-get session-nonce) u1))
      (current-capacity (default-to u0 (map-get? facility-daily-schedule 
        { facility-id: facility-id, date: scheduled-date, shift: shift }
      )))
      (max-capacity (if (is-eq shift shift-morning)
        (get morning-capacity facility)
        (if (is-eq shift shift-afternoon)
          (get afternoon-capacity facility)
          (get evening-capacity facility)
        )
      ))
    )
    (asserts! (get registered patient-data) err-unauthorized)
    (asserts! (get active facility) err-invalid-status)
    (asserts! (< current-capacity max-capacity) err-capacity-exceeded)
    (asserts! (> scheduled-date block-height) err-invalid-time)
    (asserts! (<= station-number (get total-stations facility)) err-capacity-exceeded)
    (map-set treatment-sessions session-id
      {
        patient: tx-sender,
        facility-id: facility-id,
        scheduled-date: scheduled-date,
        shift: shift,
        station-number: station-number,
        status: status-scheduled,
        duration-minutes: duration-minutes,
        treatment-notes: none,
        completed-at: none,
        provider: (get assigned-provider patient-data)
      }
    )
    (map-set facility-daily-schedule 
      { facility-id: facility-id, date: scheduled-date, shift: shift }
      (+ current-capacity u1)
    )
    (map-set patients tx-sender
      (merge patient-data { 
        total-scheduled: (+ (get total-scheduled patient-data) u1) 
      })
    )
    (var-set session-nonce session-id)
    (ok session-id)
  )
)

;; Request transportation for treatment session
(define-public (request-transportation 
    (session-id uint)
    (pickup-location (string-ascii 200))
    (scheduled-pickup uint)
    (special-needs (optional (string-ascii 200)))
  )
  (let
    (
      (session (unwrap! (map-get? treatment-sessions session-id) err-not-found))
      (transport-id (+ (var-get transport-nonce) u1))
    )
    (asserts! (is-eq tx-sender (get patient session)) err-unauthorized)
    (asserts! (< scheduled-pickup (get scheduled-date session)) err-invalid-time)
    (map-set transportation transport-id
      {
        session-id: session-id,
        patient: tx-sender,
        pickup-location: pickup-location,
        facility-id: (get facility-id session),
        scheduled-pickup: scheduled-pickup,
        status: transport-requested,
        provider: none,
        actual-pickup: none,
        actual-arrival: none,
        special-needs: special-needs
      }
    )
    (var-set transport-nonce transport-id)
    (ok transport-id)
  )
)

;; Confirm transportation pickup
(define-public (confirm-pickup (transport-id uint))
  (let
    (
      (transport (unwrap! (map-get? transportation transport-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set transportation transport-id
      (merge transport { 
        status: transport-picked-up,
        actual-pickup: (some block-height)
      })
    )
    (ok true)
  )
)

;; Confirm patient arrival at facility
(define-public (confirm-arrival (transport-id uint))
  (let
    (
      (transport (unwrap! (map-get? transportation transport-id) err-not-found))
      (session (unwrap! (map-get? treatment-sessions (get session-id transport)) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set transportation transport-id
      (merge transport { 
        status: transport-arrived,
        actual-arrival: (some block-height)
      })
    )
    (map-set treatment-sessions (get session-id transport)
      (merge session { status: status-confirmed })
    )
    (ok true)
  )
)

;; Start treatment session
(define-public (start-treatment-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? treatment-sessions session-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or 
      (is-eq (get status session) status-scheduled)
      (is-eq (get status session) status-confirmed)
    ) err-invalid-status)
    (map-set treatment-sessions session-id
      (merge session { status: status-in-progress })
    )
    (ok true)
  )
)

;; Complete treatment session
(define-public (complete-treatment-session 
    (session-id uint)
    (treatment-notes (string-ascii 500))
  )
  (let
    (
      (session (unwrap! (map-get? treatment-sessions session-id) err-not-found))
      (patient-data (unwrap! (map-get? patients (get patient session)) err-not-found))
      (adherence (unwrap! (map-get? patient-adherence (get patient session)) err-not-found))
      (new-completed (+ (get completed-sessions adherence) u1))
      (new-total (+ (get total-sessions adherence) u1))
      (new-adherence-rate (* (/ (* new-completed u100) new-total) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status session) status-in-progress) err-invalid-status)
    (map-set treatment-sessions session-id
      (merge session { 
        status: status-completed,
        treatment-notes: (some treatment-notes),
        completed-at: (some block-height)
      })
    )
    (map-set patients (get patient session)
      (merge patient-data { 
        total-completed: (+ (get total-completed patient-data) u1) 
      })
    )
    (map-set patient-adherence (get patient session)
      {
        total-sessions: new-total,
        completed-sessions: new-completed,
        missed-sessions: (get missed-sessions adherence),
        adherence-rate: new-adherence-rate
      }
    )
    (ok true)
  )
)

;; Mark session as missed
(define-public (mark-missed-session (session-id uint) (reason (string-ascii 500)))
  (let
    (
      (session (unwrap! (map-get? treatment-sessions session-id) err-not-found))
      (patient-data (unwrap! (map-get? patients (get patient session)) err-not-found))
      (adherence (unwrap! (map-get? patient-adherence (get patient session)) err-not-found))
      (new-missed (+ (get missed-sessions adherence) u1))
      (new-total (+ (get total-sessions adherence) u1))
      (new-adherence-rate (* (/ (* (get completed-sessions adherence) u100) new-total) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= block-height (get scheduled-date session)) err-invalid-time)
    (map-set treatment-sessions session-id
      (merge session { 
        status: status-missed,
        treatment-notes: (some reason)
      })
    )
    (map-set patients (get patient session)
      (merge patient-data { 
        total-missed: (+ (get total-missed patient-data) u1) 
      })
    )
    (map-set patient-adherence (get patient session)
      {
        total-sessions: new-total,
        completed-sessions: (get completed-sessions adherence),
        missed-sessions: new-missed,
        adherence-rate: new-adherence-rate
      }
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get patient information
(define-read-only (get-patient-info (patient principal))
  (map-get? patients patient)
)

;; Get facility information
(define-read-only (get-facility-info (facility-id uint))
  (map-get? facilities facility-id)
)

;; Get treatment session details
(define-read-only (get-treatment-session (session-id uint))
  (map-get? treatment-sessions session-id)
)

;; Get transportation details
(define-read-only (get-transportation-info (transport-id uint))
  (map-get? transportation transport-id)
)

;; Get provider information
(define-read-only (get-provider-info (provider principal))
  (map-get? providers provider)
)

;; Get patient adherence metrics
(define-read-only (get-patient-adherence (patient principal))
  (map-get? patient-adherence patient)
)

;; Get facility capacity for specific date and shift
(define-read-only (get-facility-capacity (facility-id uint) (date uint) (shift uint))
  (default-to u0 (map-get? facility-daily-schedule 
    { facility-id: facility-id, date: date, shift: shift }
  ))
)

;; Check if patient is registered
(define-read-only (is-patient-registered (patient principal))
  (match (map-get? patients patient)
    patient-data (get registered patient-data)
    false
  )
)

;; Check if provider is certified
(define-read-only (is-provider-certified (provider principal))
  (match (map-get? providers provider)
    provider-data (get certified provider-data)
    false
  )
)

;; Get total registered patients
(define-read-only (get-total-patients)
  (var-get patient-nonce)
)

;; Get total treatment sessions
(define-read-only (get-total-sessions)
  (var-get session-nonce)
)

;; Get total facilities
(define-read-only (get-total-facilities)
  (var-get facility-nonce)
)

