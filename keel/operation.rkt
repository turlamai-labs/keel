#lang racket/base

;; An operation is one use case an application exposes to agents and scripts:
;; a schema-command (name, typed parameters, result type, declared error
;; codes) plus a description, a permission level and a handler. CLI and MCP
;; adapters are thin layers over the same table; neither owns logic.
;;
;; Permissions are data for the application's authorization policy. This
;; module records them and never enforces them.

(require racket/format
         racket/list
         "check.rkt"
         "error.rkt"
         "schema.rkt"
         "value.rkt")

(provide (struct-out operation)
         (struct-out operation-table)
         (struct-out call-result)
         permission?
         permissions
         make-operation
         make-operation-table
         operation-table-names
         lookup-operation
         call-operation
         operation->app-value
         operation-table->app-value)

(define permissions '(read write sensitive))

(define (permission? value)
  (and (memq value permissions) #t))

(struct operation (command description permission handler)
  #:transparent
  #:guard
  (lambda (command description permission handler who)
    (unless (schema-command? command)
      (raise-argument-error who "schema-command?" command))
    (unless (string? description)
      (raise-argument-error who "string?" description))
    (unless (permission? permission)
      (raise-argument-error who "(or/c 'read 'write 'sensitive)" permission))
    (unless (procedure? handler)
      (raise-argument-error who "procedure?" handler))
    (values command description permission handler)))

;; A table pairs the operations with the application schema whose records and
;; enums their parameter and result types reference.
(struct operation-table (schema operations) #:transparent
  #:guard
  (lambda (schema operations who)
    (unless (app-schema? schema)
      (raise-argument-error who "app-schema?" schema))
    (unless (and (hash? operations) (immutable? operations)
                 (for/and ([(name operation) (in-hash operations)])
                   (and (string? name) (operation? operation)
                        (string=? name (operation-name operation)))))
      (raise-argument-error who "immutable hash from name to operation" operations))
    (values schema operations)))

;; The outcome of one call: ok with an app-value, or failed with an app-error.
(struct call-result (ok? value) #:transparent)

(define (operation-name operation)
  (schema-command-name (operation-command operation)))

(define (make-operation name
                       parameters
                       result
                       [error-codes '()]
                       #:description [description ""]
                       #:permission [permission 'read]
                       #:handler handler)
  ;; Builds the schema-command and the operation in one step.
  (operation (schema-command name parameters result error-codes)
             description
             permission
             handler))

(define (make-operation-table operations [schema (make-app-schema "operations" 0)])
  ;; Names must be unique. Parameter and result references resolve against
  ;; `schema`, so an application passes the schema it already declares.
  (unless (and (list? operations) (andmap operation? operations))
    (raise-argument-error 'make-operation-table "(listof operation?)" operations))
  (define table (make-hash))
  (for ([operation (in-list operations)])
    (define name (operation-name operation))
    (when (hash-has-key? table name)
      (raise-arguments-error 'make-operation-table "duplicate operation name" "name" name))
    (hash-set! table name operation))
  (operation-table schema (make-immutable-hash (hash->list table))))

(define (operation-table-names table)
  ;; Operation names sorted, so listings are stable.
  (unless (operation-table? table)
    (raise-argument-error 'operation-table-names "operation-table?" table))
  (sort (hash-keys (operation-table-operations table)) string<?))

(define (lookup-operation table name)
  (unless (operation-table? table)
    (raise-argument-error 'lookup-operation "operation-table?" table))
  (unless (string? name)
    (raise-argument-error 'lookup-operation "string?" name))
  (hash-ref (operation-table-operations table) name #f))

(define (canonical-input? value)
  (and (hash? value)
       (immutable? value)
       (for/and ([key (in-hash-keys value)]) (string? key))))

(define (invalid-args . entries)
  (make-app-error "invalid-args"
                  "input does not match the operation's parameters"
                  (apply hash entries)))

(define (type->datum type)
  (schema-type->app-value type))

(define (check-input table operation input)
  ;; Returns #f or an app-error describing the first problem with `input`.
  (define command (operation-command operation))
  (define parameters (schema-command-parameters command))
  (define names (for/hash ([parameter (in-list parameters)])
                 (values (schema-parameter-name parameter) parameter)))
  (cond
    [(not (canonical-input? input))
     (invalid-args "reason" "input-not-object")]
    [else
     (define unknown
       (for/or ([key (in-hash-keys input)])
         (if (hash-ref names key #f)
             #f
             (invalid-args "parameter" key "reason" "unknown"))))
     (cond
       [unknown unknown]
       [else
        (for/or ([parameter (in-list parameters)])
          (define name (schema-parameter-name parameter))
          (define type (schema-parameter-type parameter))
          (cond
            [(and (not (hash-has-key? input name)) (optional-type? type)) #f]
            [(not (hash-has-key? input name))
             (invalid-args "parameter" name "reason" "missing")]
            [else
             (define failure
               (type-mismatch type (hash-ref input name) (operation-table-schema table)))
             (if failure
                 (invalid-args "parameter" name
                               "reason" "type"
                               "expected" (type->datum type))
                 #f)]))])]))

(define (call-operation table name input)
  ;; Validates `input` against the operation's parameters, then calls the
  ;; handler with the supplied arguments. Business failures come back as the
  ;; app-error the handler returned; argument problems come back as
  ;; invalid-args; a result that does not match the declared result type
  ;; comes back as internal-error.
  (define operation (lookup-operation table name))
  (cond
    [(not operation)
     (call-result #f (make-app-error "unknown-operation" "no such operation"
                                      (hash "name" name)))]
    [else
     (define problem (check-input table operation input))
     (cond
       [problem (call-result #f problem)]
       [else
        (define result ((operation-handler operation) input))
        (cond
          [(app-error? result) (call-result #f result)]
          [else
           (define expected (schema-command-result (operation-command operation)))
           (define failure (type-mismatch expected result (operation-table-schema table)))
           (if failure
               (call-result #f (make-app-error "internal-error"
                                               "operation result does not match its declared type"
                                               (hash "operation" name
                                                     "expected" (type->datum expected))))
               (call-result #t (if (equal? expected Unit) app-null result)))])])]))

(define (parameter->app-value parameter)
  (define type (schema-parameter-type parameter))
  (hash "name" (schema-parameter-name parameter)
        "type" (type->datum type)
        "optional" (if (optional-type? type) #t #f)))

(define (operation->app-value operation)
  ;; The normative introspection value for one operation.
  (define command (operation-command operation))
  (hash "name" (schema-command-name command)
        "description" (operation-description operation)
        "permission" (symbol->string (operation-permission operation))
        "parameters" (map parameter->app-value (schema-command-parameters command))
        "result" (type->datum (schema-command-result command))
        "errors" (schema-command-error-codes command)))

(define (operation-table->app-value table)
  ;; Operations sorted by name, so the listing is stable.
  (unless (operation-table? table)
    (raise-argument-error 'operation-table->app-value "operation-table?" table))
  (map operation->app-value
       (sort (hash-values (operation-table-operations table)) string<? #:key operation-name)))
