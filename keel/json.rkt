#lang racket/base

;; JSON text for the Keel v1 value union. Maps are written with keys in
;; UTF-8 byte order so the same value always produces the same text. Int64
;; stays an exact integer and Float64 stays an inexact real, so a round trip
;; preserves the value tag. JSON has no byte string: Bytes values are
;; rejected here and travel as Base64 only when an application says so.
;;
;; The core `json` collection ships with every Racket installation; it is
;; not an additional package dependency.

(require json
         racket/list
         racket/port
         "error.rkt"
         "value.rkt")

(provide write-app-json
         app-value->json-string
         read-app-json
         json-string->app-value)

(define (utf8-key<? left right)
  (bytes<? (string->bytes/utf-8 left)
           (string->bytes/utf-8 right)))

(define (write-json-value value out)
  (cond
    [(app-null? value) (display "null" out)]
    [(boolean? value) (display (if value "true" "false") out)]
    [(exact-integer? value) (display value out)]
    [(real? value) (display (real->double-flonum value) out)]
    [(string? value) (write-json value out)]
    [(bytes? value)
     (error 'write-app-json "byte strings have no JSON form; encode them explicitly")]
    [(app-error? value)
     (write-map (list (cons "code" (app-error-code value))
                      (cons "message" (app-error-message value))
                      (cons "data" (app-error-data value)))
                out)]
    [(list? value)
     (display "[" out)
     (for ([item (in-list value)] [index (in-naturals)])
       (unless (zero? index) (display "," out))
       (write-json-value item out))
     (display "]" out)]
    [(hash? value)
     (write-map (for/list ([key (in-hash-keys value)])
                  (cons key (hash-ref value key)))
                out)]
    [else (error 'write-app-json "value is not in the keel v1 union")]))

(define (write-map entries out)
  (define sorted (sort entries utf8-key<? #:key car))
  (display "{" out)
  (for ([entry (in-list sorted)] [index (in-naturals)])
    (unless (zero? index) (display "," out))
    (write-json (car entry) out)
    (display ":" out)
    (write-json-value (cdr entry) out))
  (display "}" out))

(define (write-app-json value [out (current-output-port)])
  ;; Writes `value` as one line of JSON with map keys in UTF-8 byte order.
  (unless (app-value? value)
    (raise-argument-error 'write-app-json "app-value?" value))
  (write-json-value value out))

(define (app-value->json-string value)
  ;; Same text as write-app-json, returned as a string.
  (define out (open-output-string))
  (write-app-json value out)
  (get-output-string out))

(define (normalize-key key)
  (cond
    [(symbol? key) (symbol->string key)]
    [(string? key) key]
    [else (error 'read-app-json "JSON object key is not a string")]))

(define (normalize value)
  (cond
    [(eq? value 'null) app-null]
    [(null? value) '()]
    [(pair? value) (map normalize value)]
    [(hash? value)
     (for/hash ([(key item) (in-hash value)])
       (values (normalize-key key) (normalize item)))]
    [(and (real? value) (inexact? value))
     (if (= value 0) 0.0 value)]
    [else value]))

(define (read-app-json [in (current-input-port)])
  ;; Reads exactly one JSON value and rejects trailing content. JSON null
  ;; becomes app-null, arrays become lists, objects become canonical maps
  ;; with string keys. Structured errors are not reconstructed: an error
  ;; object reads back as an ordinary map.
  (define value
    (with-handlers ([exn:fail?
                     (lambda (failure)
                       (raise-arguments-error 'read-app-json
                                              "input is not valid JSON"
                                              "detail"
                                              (exn-message failure)))])
      (read-json in)))
  (unless (eof-object? (peek-char in))
    (raise-arguments-error 'read-app-json "trailing content after the JSON value"))
  (normalize value))

(define (json-string->app-value text)
  ;; Reads one JSON value from a string.
  (unless (string? text)
    (raise-argument-error 'json-string->app-value "string?" text))
  (with-input-from-string text read-app-json))
