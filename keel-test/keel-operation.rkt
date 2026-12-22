#lang racket/base

(require rackunit
         racket/file
         racket/list
         racket/string
         "../keel/error.rkt"
         "../keel/error.rkt"
         "../keel/operation.rkt"
         "../keel/schema.rkt"
         "../keel/value.rkt")

(define TaskStatus (schema-enum 'TaskStatus '(backlog active done)))

(define Task
  (schema-record
   'Task
   (list (schema-field 'id Int64)
         (schema-field 'title String)
         (schema-field 'status (reference-type 'TaskStatus))
         (schema-field 'notes (optional-type String)))))

(define schema (make-app-schema "ops-test" 1
                               #:records (list Task)
                               #:enums (list TaskStatus)))

(define echo
  (make-operation 'echo
                  (list (schema-parameter 'text String)
                        (schema-parameter 'times (optional-type Int64)))
                  (list-type String)
                  #:description "Repeat text"
                  #:handler
                  (lambda (input)
                    (define times (hash-ref input "times" 1))
                    (make-list times (hash-ref input "text")))))

(define add
  (make-operation 'add
                  (list (schema-parameter 'a Int64) (schema-parameter 'b Int64))
                  Int64
                  #:permission 'write
                  #:handler
                  (lambda (input) (+ (hash-ref input "a") (hash-ref input "b")))))

(define fail
  (make-operation 'fail '() Unit
                  '("teapot")
                  #:handler
                  (lambda (_)
                    (make-app-error "teapot" "short and stout" (hash "x" 1)))))

(define wrong-result
  (make-operation 'wrong-result '() Int64 #:handler (lambda (_) "not a number")))

(define make-task
  (make-operation 'make-task
                  (list (schema-parameter 'title String))
                  (reference-type 'Task)
                  #:handler
                  (lambda (input)
                    (hash "id" 1 "title" (hash-ref input "title") "status" "backlog"))))

(define table
  (make-operation-table (list echo add fail wrong-result make-task) schema))

(check-equal? (operation-table-names table)
              '("add" "echo" "fail" "make-task" "wrong-result"))

(check-exn exn:fail:contract?
          (lambda () (make-operation-table (list echo echo) schema)))

;; Guards.
(check-exn exn:fail:contract?
          (lambda ()
            (make-operation 'bad '() Unit #:permission 'root #:handler void)))
(check-exn exn:fail:contract?
          (lambda () (make-operation 'bad '() Unit #:handler "not a procedure")))

;; Success with an optional argument present and absent.
(define twice (call-operation table "echo" (hash "text" "hi" "times" 2)))
(check-true (call-result-ok? twice))
(check-equal? (call-result-value twice) '("hi" "hi"))
(define once (call-operation table "echo" (hash "text" "hi")))
(check-equal? (call-result-value once) '("hi"))

;; A Unit result normalizes to app-null.
(define failed (call-operation table "fail" (hash)))
(check-false (call-result-ok? failed))
(check-equal? (app-error-code (call-result-value failed)) "teapot")
(check-equal? (app-error-data (call-result-value failed)) (hash "x" 1))

;; Argument problems are invalid-args with a stable data shape.
(define (error-code name input)
  (define result (call-operation table name input))
  (and (not (call-result-ok? result)) (app-error-code (call-result-value result))))
(define (error-data name input)
  (app-error-data (call-result-value (call-operation table name input))))

(check-equal? (error-code "echo" (hash "text" 1)) "invalid-args")
(check-equal? (hash-ref (error-data "echo" (hash "text" 1)) "reason") "type")
(check-equal? (hash-ref (error-data "echo" (hash "text" 1)) "parameter") "text")
(check-equal? (hash-ref (error-data "echo" (hash "times" 2)) "reason") "missing")
(check-equal? (hash-ref (error-data "echo" (hash "text" "a" "other" 1)) "reason")
              "unknown")
(check-equal? (error-code "echo" '()) "invalid-args")
(check-equal? (error-code "nope" (hash)) "unknown-operation")

;; A result that breaks the declared type is reported, not returned.
(check-equal? (error-code "wrong-result" (hash)) "internal-error")

;; Record results check against the table's schema.
(check-true (call-result-ok? (call-operation table "make-task" (hash "title" "x"))))
(check-equal? (error-code "make-task" (hash "title" 1)) "invalid-args")

;; Introspection is stable and complete.
(define listing (operation-table->app-value table))
(check-equal? (hash-ref (car listing) "name") "add")
(check-equal? (hash-ref (car listing) "permission") "write")
(check-equal? (hash-ref (cadr listing) "description") "Repeat text")
(define echo-parameters (hash-ref (cadr listing) "parameters"))
(check-true (hash-ref (cadr echo-parameters) "optional"))
(check-false (hash-ref (car echo-parameters) "optional"))
(check-equal? (hash-ref (list-ref listing 2) "errors") '("teapot"))
