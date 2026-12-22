#lang racket/base

;; Checking is the validation half of the schema vocabulary: a type names a
;; shape, and this module decides whether a value fits that shape. Records
;; are closed: a map with a key the record does not declare does not match.
;; References resolve against the records and enums of one app schema.

(require racket/format
         racket/list
         racket/math
         racket/string
         "error.rkt"
         "schema.rkt"
         "value.rkt")

(provide app-value-matches-type?
         check-app-value
         type-mismatch
         type->string
         mismatch-path
         mismatch-expected)

;; One failed check: the path from the value root and what was expected.
(struct mismatch (path expected) #:transparent)

(define int64-min (- (expt 2 63)))
(define int64-max (sub1 (expt 2 63)))

(define (finite-inexact-real? value)
  (and (real? value)
       (inexact? value)
       (not (nan? value))
       (not (infinite? value))))

(define (canonical-map? value)
  (and (hash? value)
       (immutable? value)
       (for/and ([key (in-hash-keys value)]) (string? key))))

(define (scalar-matches? name value)
  (case name
    [(Null) (app-null? value)]
    [(Bool) (boolean? value)]
    [(Int64) (and (exact-integer? value) (<= int64-min value int64-max))]
    [(Float64) (finite-inexact-real? value)]
    [(String) (string? value)]
    [(Bytes) (bytes? value)]
    [(Value) (app-value? value)]
    [(Error) (app-error? value)]
    [(Unit) (app-null? value)]
    [else #f]))

;; A short human-readable name for a type, used in diagnostics only.
(define (type->string type)
  (cond
    [(scalar-type? type) (symbol->string (scalar-type-name type))]
    [(list-type? type)
     (format "(Listof ~a)" (type->string (list-type-element type)))]
    [(map-type? type)
     (format "(Map ~a)" (type->string (map-type-value type)))]
    [(optional-type? type)
     (format "(Optional ~a)" (type->string (optional-type-element type)))]
    [(reference-type? type)
     (format "(Ref ~a)" (reference-type-name type))]
    [else "a schema type"]))

(define (path->string path)
  (if (null? path)
      "value"
      (string-join (map (lambda (segment) (format "~a" segment)) path) ".")))

(define (extend path segment)
  (append path (list segment)))

;; Returns #f when `value` matches `type`, otherwise the first mismatch with
;; its path from the value root.
(define (type-mismatch type value schema [path '()])
  (cond
    [(scalar-type? type)
     (if (scalar-matches? (scalar-type-name type) value)
         #f
         (mismatch path (type->string type)))]
    [(list-type? type)
     (cond
       [(not (list? value)) (mismatch path (type->string type))]
       [else
        (for/or ([item (in-list value)] [index (in-naturals)])
          (type-mismatch (list-type-element type) item schema
                         (extend path (format "[~a]" index))))])]
    [(map-type? type)
     (cond
       [(not (canonical-map? value)) (mismatch path (type->string type))]
       [else
        (for/or ([(key item) (in-hash value)])
          (type-mismatch (map-type-value type) item schema (extend path key)))])]
    [(optional-type? type)
     (if (app-null? value)
         #f
         (type-mismatch (optional-type-element type) value schema path))]
    [(reference-type? type)
     (reference-mismatch (reference-type-name type) value schema path)]
    [else (mismatch path "a schema type")]))

(define (reference-mismatch name value schema path)
  (define record (findf (lambda (record) (string=? (schema-record-name record) name))
                       (app-schema-records schema)))
  (define enum (findf (lambda (enum) (string=? (schema-enum-name enum) name))
                      (app-schema-enums schema)))
  (cond
    [record (record-mismatch record value schema path)]
    [enum
     (if (and (string? value) (member value (schema-enum-cases enum)))
         #f
         (mismatch path (type->string (reference-type name))))]
    [else (error 'type-mismatch "unknown reference: ~a" name)]))

(define (record-mismatch record value schema path)
  (if (not (canonical-map? value))
      (mismatch path (type->string (reference-type (schema-record-name record))))
      (let ([fields (map (lambda (field) (cons (schema-field-name field) field))
                         (schema-record-fields record))])
        (define known (for/hash ([entry (in-list fields)]) (values (car entry) #t)))
        (define unknown-key
          (for/or ([key (in-hash-keys value)])
            (if (hash-ref known key #f)
                #f
                (mismatch (extend path key) "a declared field"))))
        (cond
          [unknown-key unknown-key]
          [else
           (for/or ([entry (in-list fields)])
             (define name (car entry))
             (define field (cdr entry))
             (define present (hash-has-key? value name))
             (cond
               [(and (not present) (optional-type? (schema-field-type field))) #f]
               [(not present)
                (mismatch (extend path name) "a value for the required field")]
               [else
                (type-mismatch (schema-field-type field) (hash-ref value name) schema
                               (extend path name))]))]))))

(define (app-value-matches-type? type value schema)
  ;; #t when `value` fits `type` under the records and enums of `schema`.
  (unless (schema-type? type)
    (raise-argument-error 'app-value-matches-type? "schema-type?" type))
  (unless (app-schema? schema)
    (raise-argument-error 'app-value-matches-type? "app-schema?" schema))
  (not (type-mismatch type value schema)))

(define (check-app-value type value schema [who 'check-app-value])
  ;; Returns `value` when it fits `type`; otherwise raises exn:fail naming the
  ;; path and the expected type of the first mismatch.
  (define failure (type-mismatch type value schema))
  (when failure
    (raise (exn:fail
            (format "~a: ~a does not match ~a"
                    who
                    (path->string (mismatch-path failure))
                    (mismatch-expected failure))
            (current-continuation-marks))))
  value)
