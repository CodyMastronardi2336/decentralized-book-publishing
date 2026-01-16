;; title: manuscript-registry
;; version: 1.0.0
;; summary: Manages book manuscript registration, metadata, and publication status
;; description: A comprehensive registry for book manuscripts with author attribution,
;;              version tracking, ISBN assignment, and publication lifecycle management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-isbn (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-not-author (err u106))
(define-constant err-invalid-royalty (err u107))

;; Publication status constants
(define-constant status-draft "draft")
(define-constant status-review "review")
(define-constant status-published "published")
(define-constant status-archived "archived")

;; Data Variables
(define-data-var manuscript-count uint u0)
(define-data-var next-manuscript-id uint u1)
(define-data-var next-isbn uint u1000000000000)

;; Data Maps
(define-map manuscripts
  uint
  {
    author: principal,
    title: (string-utf8 200),
    genre: (string-ascii 50),
    description: (string-utf8 500),
    isbn: (string-ascii 13),
    publication-status: (string-ascii 20),
    version: uint,
    created-at: uint,
    updated-at: uint,
    published-at: (optional uint)
  }
)

(define-map manuscript-metadata
  uint
  {
    word-count: uint,
    page-count: uint,
    language: (string-ascii 10),
    publisher: (optional (string-utf8 100)),
    cover-image-hash: (optional (buff 32)),
    content-hash: (buff 32),
    tags: (list 10 (string-ascii 30))
  }
)

(define-map manuscript-royalties
  uint
  {
    royalty-percentage: uint,
    price: uint,
    total-sales: uint,
    total-revenue: uint
  }
)

(define-map manuscript-versions
  {manuscript-id: uint, version: uint}
  {
    content-hash: (buff 32),
    updated-by: principal,
    updated-at: uint,
    change-notes: (string-utf8 200)
  }
)

(define-map co-authors
  {manuscript-id: uint, author: principal}
  {
    royalty-share: uint,
    added-at: uint,
    role: (string-ascii 50)
  }
)

(define-map author-manuscripts
  {author: principal, index: uint}
  uint
)

(define-map author-manuscript-count
  principal
  uint
)

(define-map isbn-to-manuscript
  (string-ascii 13)
  uint
)

(define-map manuscript-licenses
  uint
  {
    license-type: (string-ascii 50),
    terms: (string-utf8 500),
    expiry: (optional uint),
    transferable: bool
  }
)

(define-map manuscript-reviews
  {manuscript-id: uint, reviewer: principal}
  {
    rating: uint,
    review-text-hash: (optional (buff 32)),
    reviewed-at: uint
  }
)

;; Public Functions

(define-public (register-manuscript
    (title (string-utf8 200))
    (genre (string-ascii 50))
    (description (string-utf8 500))
    (content-hash (buff 32))
    (word-count uint)
    (language (string-ascii 10)))
  (let
    (
      (manuscript-id (var-get next-manuscript-id))
      (isbn (generate-isbn))
      (author-count (default-to u0 (map-get? author-manuscript-count tx-sender)))
    )
    (asserts! (> (len title) u0) err-invalid-status)
    
    (map-set manuscripts manuscript-id {
      author: tx-sender,
      title: title,
      genre: genre,
      description: description,
      isbn: isbn,
      publication-status: status-draft,
      version: u1,
      created-at: stacks-block-height,
      updated-at: stacks-block-height,
      published-at: none
    })
    
    (map-set manuscript-metadata manuscript-id {
      word-count: word-count,
      page-count: (/ word-count u250),
      language: language,
      publisher: none,
      cover-image-hash: none,
      content-hash: content-hash,
      tags: (list)
    })
    
    (map-set manuscript-royalties manuscript-id {
      royalty-percentage: u100,
      price: u0,
      total-sales: u0,
      total-revenue: u0
    })
    
    (map-set manuscript-versions {manuscript-id: manuscript-id, version: u1} {
      content-hash: content-hash,
      updated-by: tx-sender,
      updated-at: stacks-block-height,
      change-notes: u"Initial version"
    })
    
    (map-set isbn-to-manuscript isbn manuscript-id)
    (map-set author-manuscripts {author: tx-sender, index: author-count} manuscript-id)
    (map-set author-manuscript-count tx-sender (+ author-count u1))
    
    (var-set next-manuscript-id (+ manuscript-id u1))
    (var-set manuscript-count (+ (var-get manuscript-count) u1))
    
    (ok manuscript-id)
  )
)

(define-public (update-manuscript
    (manuscript-id uint)
    (title (string-utf8 200))
    (description (string-utf8 500))
    (content-hash (buff 32))
    (change-notes (string-utf8 200)))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
      (new-version (+ (get version manuscript) u1))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    (asserts! (not (is-eq (get publication-status manuscript) status-published)) err-invalid-status)
    
    (map-set manuscripts manuscript-id
      (merge manuscript {
        title: title,
        description: description,
        version: new-version,
        updated-at: stacks-block-height
      })
    )
    
    (map-set manuscript-versions {manuscript-id: manuscript-id, version: new-version} {
      content-hash: content-hash,
      updated-by: tx-sender,
      updated-at: stacks-block-height,
      change-notes: change-notes
    })
    
    (ok new-version)
  )
)

(define-public (update-publication-status
    (manuscript-id uint)
    (new-status (string-ascii 20)))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    
    (map-set manuscripts manuscript-id
      (merge manuscript {
        publication-status: new-status,
        updated-at: stacks-block-height,
        published-at: (if (is-eq new-status status-published)
          (some stacks-block-height)
          (get published-at manuscript)
        )
      })
    )
    
    (ok true)
  )
)

(define-public (add-co-author
    (manuscript-id uint)
    (co-author principal)
    (royalty-share uint)
    (role (string-ascii 50)))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
      (current-royalties (unwrap! (map-get? manuscript-royalties manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    (asserts! (<= royalty-share u100) err-invalid-royalty)
    (asserts! (is-none (map-get? co-authors {manuscript-id: manuscript-id, author: co-author})) err-already-exists)
    
    (map-set co-authors {manuscript-id: manuscript-id, author: co-author} {
      royalty-share: royalty-share,
      added-at: stacks-block-height,
      role: role
    })
    
    (ok true)
  )
)

(define-public (set-manuscript-price
    (manuscript-id uint)
    (price uint)
    (royalty-percentage uint))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
      (royalties (unwrap! (map-get? manuscript-royalties manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    (asserts! (<= royalty-percentage u100) err-invalid-royalty)
    
    (map-set manuscript-royalties manuscript-id
      (merge royalties {
        price: price,
        royalty-percentage: royalty-percentage
      })
    )
    
    (ok true)
  )
)

(define-public (set-license
    (manuscript-id uint)
    (license-type (string-ascii 50))
    (terms (string-utf8 500))
    (expiry (optional uint))
    (transferable bool))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    
    (map-set manuscript-licenses manuscript-id {
      license-type: license-type,
      terms: terms,
      expiry: expiry,
      transferable: transferable
    })
    
    (ok true)
  )
)

(define-public (update-metadata
    (manuscript-id uint)
    (word-count uint)
    (cover-image-hash (optional (buff 32)))
    (tags (list 10 (string-ascii 30))))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
      (metadata (unwrap! (map-get? manuscript-metadata manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get author manuscript) tx-sender) err-not-author)
    
    (map-set manuscript-metadata manuscript-id
      (merge metadata {
        word-count: word-count,
        page-count: (/ word-count u250),
        cover-image-hash: cover-image-hash,
        tags: tags
      })
    )
    
    (ok true)
  )
)

(define-public (submit-review
    (manuscript-id uint)
    (rating uint)
    (review-text-hash (optional (buff 32))))
  (begin
    (asserts! (is-some (map-get? manuscripts manuscript-id)) err-not-found)
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-status)
    
    (map-set manuscript-reviews {manuscript-id: manuscript-id, reviewer: tx-sender} {
      rating: rating,
      review-text-hash: review-text-hash,
      reviewed-at: stacks-block-height
    })
    
    (ok true)
  )
)

(define-public (record-sale (manuscript-id uint) (sale-amount uint))
  (let
    (
      (manuscript (unwrap! (map-get? manuscripts manuscript-id) err-not-found))
      (royalties (unwrap! (map-get? manuscript-royalties manuscript-id) err-not-found))
    )
    (asserts! (is-eq (get publication-status manuscript) status-published) err-invalid-status)
    
    (map-set manuscript-royalties manuscript-id
      (merge royalties {
        total-sales: (+ (get total-sales royalties) u1),
        total-revenue: (+ (get total-revenue royalties) sale-amount)
      })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-manuscript (manuscript-id uint))
  (ok (map-get? manuscripts manuscript-id))
)

(define-read-only (get-manuscript-by-isbn (isbn (string-ascii 13)))
  (match (map-get? isbn-to-manuscript isbn)
    manuscript-id (ok (map-get? manuscripts manuscript-id))
    (ok none)
  )
)

(define-read-only (get-manuscript-metadata (manuscript-id uint))
  (ok (map-get? manuscript-metadata manuscript-id))
)

(define-read-only (get-manuscript-royalties (manuscript-id uint))
  (ok (map-get? manuscript-royalties manuscript-id))
)

(define-read-only (get-manuscript-version (manuscript-id uint) (version uint))
  (ok (map-get? manuscript-versions {manuscript-id: manuscript-id, version: version}))
)

(define-read-only (get-co-author (manuscript-id uint) (author principal))
  (ok (map-get? co-authors {manuscript-id: manuscript-id, author: author}))
)

(define-read-only (get-author-manuscript (author principal) (index uint))
  (match (map-get? author-manuscripts {author: author, index: index})
    manuscript-id (ok (some manuscript-id))
    (ok none)
  )
)

(define-read-only (get-author-manuscript-count (author principal))
  (ok (default-to u0 (map-get? author-manuscript-count author)))
)

(define-read-only (get-manuscript-license (manuscript-id uint))
  (ok (map-get? manuscript-licenses manuscript-id))
)

(define-read-only (get-manuscript-review (manuscript-id uint) (reviewer principal))
  (ok (map-get? manuscript-reviews {manuscript-id: manuscript-id, reviewer: reviewer}))
)

(define-read-only (get-total-manuscript-count)
  (ok (var-get manuscript-count))
)

(define-read-only (is-manuscript-published (manuscript-id uint))
  (match (map-get? manuscripts manuscript-id)
    manuscript (ok (is-eq (get publication-status manuscript) status-published))
    (ok false)
  )
)

(define-read-only (get-manuscript-author (manuscript-id uint))
  (match (map-get? manuscripts manuscript-id)
    manuscript (ok (some (get author manuscript)))
    (ok none)
  )
)

;; Private Functions

(define-private (generate-isbn)
  (let
    (
      (current-isbn (var-get next-isbn))
    )
    (var-set next-isbn (+ current-isbn u1))
    "9781234567890"
  )
)

