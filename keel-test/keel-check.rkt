#lang racket/base

(require rackunit
         racket/file
         racket/list
         racket/string
         "../keel/check.rkt"
         "../keel/schema.rkt"
         "../keel/value.rkt")

(define TaskStatus (schema-enum 'TaskStatus '(backlog active done)))

(define Task
  (schema-record
   'Task
   (list (schema-field 'id Int64)
         (schema-field 'title String)
         (schema-field 'status (reference-type 'TaskStatus))
         (schema-field 'notes (optional-type String))
         (schema-field 'tags (list-type String)))))

(define schema (make-app-schema "check-test" 1
                               #:records (list Task)
                               #:enums (list TaskStatus)))

(define task
  (hash "id" 1 "title" "Write tests" "status" "active"
        "tags" (list "keel")))

(check-true (app-value-matches-type? Int64 7 schema))
(check-false (app-value-matches-type? Int64 7.0 schema))
(check-false (app-value-matches-type? Int64 (expt 2 63) schema))
(check-true (app-value-matches-type? Float64 1.5 schema))
(check-false (app-value-matches-type? Float64 1 schema))
(check-false (app-value-matches-type? Float64 +inf.0 schema))
(check-true (app-value-matches-type? Bool #f schema))
(check-true (app-value-matches-type? String "x" schema))
(check-true (app-value-matches-type? Bytes #"x" schema))
(check-true (app-value-matches-type? Unit app-null schema))
(check-true (app-value-matches-type? Null app-null schema))
(check-false (app-value-matches-type? Null #f schema))
(check-true (app-value-matches-type? Value (hash "a" (list 1 2)) schema))
(check-true (app-value-matches-type? Error (make-app-error "x" "y") schema))
(check-false (app-value-matches-type? Error "x" schema))

(check-true (app-value-matches-type? (list-type Int64) (list 1 2 3) schema))
(check-false (app-value-matches-type? (list-type Int64) (list 1 2.0) schema))
(check-true (app-value-matches-type? (map-type Int64) (hash "a" 1) schema))
(check-false (app-value-matches-type? (map-type Int64) (hash "a" "1") schema))
(check-true (app-value-matches-type? (optional-type String) app-null schema))
(check-false (app-value-matches-type? (optional-type String) 1 schema))

(check-true (app-value-matches-type? (reference-type 'TaskStatus) "backlog" schema))
(check-false (app-value-matches-type? (reference-type 'TaskStatus) "later" schema))
(check-false (app-value-matches-type? (reference-type 'TaskStatus) 1 schema))

(check-true (app-value-matches-type? (reference-type 'Task) task schema))
(check-true (app-value-matches-type? (reference-type 'Task)
                                    (hash-set task "notes" "today")
                                    schema))
;; Required field missing.
(check-false (app-value-matches-type? (reference-type 'Task)
                                      (hash-remove task "title")
                                      schema))
;; Records are closed: an undeclared key does not match.
(check-false (app-value-matches-type? (reference-type 'Task)
                                      (hash-set task "extra" 1)
                                      schema))
;; Nested mismatch inside a list inside a record.
(check-false (app-value-matches-type? (reference-type 'Task)
                                      (hash-set task "tags" (list "a" 1))
                                      schema))

(define (mismatch-path-of type value)
  (define failure (type-mismatch type value schema))
  (and failure (string-join (mismatch-path failure) ".")))

(check-equal? (mismatch-path-of Int64 "x") "")
(check-equal? (mismatch-path-of (list-type Int64) (list 1 "x")) "[1]")
(check-equal? (mismatch-path-of (reference-type 'Task) (hash-set task "extra" 1))
              "extra")
(check-equal? (mismatch-path-of (reference-type 'Task) (hash-remove task "title"))
              "title")
(check-equal? (mismatch-path-of (reference-type 'Task)
                                (hash-set task "tags" (list "a" 1)))
              "tags.[1]")

(check-equal? (type->string Int64) "Int64")
(check-equal? (type->string (list-type String)) "(Listof String)")
(check-equal? (type->string (reference-type "Task")) "(Ref Task)")

(check-equal? (check-app-value Int64 3 schema) 3)
(check-exn exn:fail?
          (lambda ()
            (check-app-value (reference-type 'Task) (hash-remove task "title") schema)))

(check-exn exn:fail:contract?
          (lambda () (app-value-matches-type? 'nope 1 schema)))
