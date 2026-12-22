#lang racket/base

(require rackunit
         "../keel/json.rkt"
         "../keel/value.rkt")

;; Map keys come out in UTF-8 byte order regardless of hash iteration order.
(check-equal? (app-value->json-string (hash "b" 1 "a" (hash "z" #t "y" #f)))
              "{\"a\":{\"y\":false,\"z\":true},\"b\":1}")

(check-equal? (app-value->json-string app-null) "null")
(check-equal? (app-value->json-string (list 1 2.5 "x" #t)) "[1,2.5,\"x\",true]")
(check-equal? (app-value->json-string (hash "n" 1.5)) "{\"n\":1.5}")
(check-equal? (app-value->json-string (hash "s" "a\"b\\c\n")) 
              "{\"s\":\"a\\\"b\\\\c\\n\"}")

;; Structured errors are written as code/message/data objects.
(check-equal? (app-value->json-string
               (make-app-error "not-found" "missing" (hash "id" 7)))
              "{\"code\":\"not-found\",\"data\":{\"id\":7},\"message\":\"missing\"}")

(check-exn exn:fail? (lambda () (app-value->json-string #"raw")))

;; Round trips keep Int64 exact and Float64 inexact.
(define (round-trip text) (app-value->json-string (json-string->app-value text)))
(check-equal? (round-trip "{\"a\":1,\"b\":1.0,\"c\":null,\"d\":[1,\"x\",true]}")
              "{\"a\":1,\"b\":1.0,\"c\":null,\"d\":[1,\"x\",true]}")
(check-equal? (json-string->app-value "null") app-null)
(check-equal? (json-string->app-value "[]") '())
(check-true (exact-integer? (hash-ref (json-string->app-value "{\"a\":1}") "a")))
(check-false (exact-integer? (hash-ref (json-string->app-value "{\"a\":1.0}") "a")))
(check-equal? (json-string->app-value "{\"a\":1e2}")
              (hash "a" 100.0))

(check-exn exn:fail? (lambda () (json-string->app-value "{\"a\":")))
(check-exn exn:fail? (lambda () (json-string->app-value "{} {}")))
(check-exn exn:fail:contract? (lambda () (json-string->app-value 5)))

(define (port-round-trip text)
  (define out (open-output-string))
  (write-app-json (json-string->app-value text) out)
  (get-output-string out))
(check-equal? (port-round-trip "{\"b\":{\"d\":1,\"c\":2},\"a\":3}")
              "{\"a\":3,\"b\":{\"c\":2,\"d\":1}}")
