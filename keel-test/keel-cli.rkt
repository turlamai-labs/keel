#lang racket/base

(require rackunit
         racket/file
         racket/list
         racket/string
         racket/string
         "../keel/cli.rkt"
         "../keel/json.rkt"
         "../keel/operation.rkt"
         "../keel/schema.rkt"
         "../keel/value.rkt")

(define TaskStatus (schema-enum 'TaskStatus '(backlog active done)))

(define Task
  (schema-record
   'Task
   (list (schema-field 'id Int64)
         (schema-field 'title String)
         (schema-field 'done Bool))))

(define schema (make-app-schema "cli-test" 1
                               #:records (list Task)
                               #:enums (list TaskStatus)))

(define greet
  (make-operation 'greet
                  (list (schema-parameter 'name String)
                        (schema-parameter 'loud (optional-type Bool)))
                  String
                  #:description "Greet someone"
                  #:handler
                  (lambda (input)
                    (if (eq? (hash-ref input "loud" #f) #t)
                        (string-upcase (hash-ref input "name"))
                        (hash-ref input "name")))))

(define add
  (make-operation 'add
                  (list (schema-parameter 'a Int64) (schema-parameter 'b Float64))
                  Float64
                  #:handler
                  (lambda (input) (+ (hash-ref input "a") (hash-ref input "b")))))

(define tags
  (make-operation 'tags
                  (list (schema-parameter 'tags (list-type String)))
                  Int64
                  #:handler
                  (lambda (input) (length (hash-ref input "tags")))))

(define task
  (make-operation 'task
                  (list (schema-parameter 'status (reference-type 'TaskStatus)))
                  (reference-type 'Task)
                  #:handler
                  (lambda (input)
                    (hash "id" 1 "title" (hash-ref input "status") "done" #f))))

(define quit
  (make-operation 'quit '() Unit #:handler (lambda (_) app-null)))

(define reject
  (make-operation 'reject '() Unit
                  '("denied")
                  #:handler
                  (lambda (_)
                    (make-app-error "denied" "not allowed" (hash "why" "test")))))

(define table
  (make-operation-table (list greet add tags task quit reject) schema))

(define (run . arguments)
  (define out (open-output-string))
  (define code (operations-cli table arguments #:program "demo" #:version "0.1"
                               #:out out))
  (values code (get-output-string out)))

(define (run->json . arguments)
  (define-values (code text) (apply run arguments))
  (values code (json-string->app-value (string-trim text))))

;; Listing.
(define-values (list-code listing) (run->json))
(check-equal? list-code exit-ok)
(check-equal? (hash-ref listing "program") "demo")
(check-equal? (hash-ref listing "version") "0.1")
(check-equal? (map (lambda (operation) (hash-ref operation "name"))
                   (hash-ref listing "operations"))
              '("add" "greet" "quit" "reject" "tags" "task"))
(check-equal? list-code exit-ok)

;; One operation's help.
(define-values (help-code help) (run->json "greet" "--help"))
(check-equal? help-code exit-ok)
(check-equal? (hash-ref help "description") "Greet someone")
(check-equal? (map (lambda (parameter) (hash-ref parameter "name"))
                  (hash-ref help "parameters"))
              '("name" "loud"))

;; String arguments are literal; Booleans parse from text.
(let-values ([(code result) (run->json "greet" "name=Hello World")])
  (check-equal? code exit-ok)
  (check-equal? result "Hello World"))
(let-values ([(code result) (run->json "greet" "name=Hello World" "loud=true")])
  (check-equal? code exit-ok)
  (check-equal? result "HELLO WORLD"))
(let-values ([(code result) (run->json "greet" "loud=false" "name=a=b")])
  (check-equal? code exit-ok)
  (check-equal? result "a=b"))

;; Typed numeric arguments.
(let-values ([(code result) (run->json "add" "a=2" "b=0.5")])
  (check-equal? code exit-ok)
  (check-equal? result 2.5))
(let-values ([(code result) (run->json "add" "a=2" "b=1")])
  (check-equal? code exit-ok)
  (check-equal? result 3.0))

;; The flag spellings mean the same as key=value.
(let-values ([(code result) (run->json "greet" "--name" "Hello World" "--loud=true")])
  (check-equal? code exit-ok)
  (check-equal? result "HELLO WORLD"))
(let-values ([(code result) (run->json "add" "--a" "2" "--b" "0.5")])
  (check-equal? code exit-ok)
  (check-equal? result 2.5))
(let-values ([(code result) (run->json "greet" "name=a=b" "--loud" "false")])
  (check-equal? code exit-ok)
  (check-equal? result "a=b"))

;; Compound arguments are JSON text; references resolve against the schema.
(let-values ([(code result) (run->json "tags" "tags=[\"a\",\"b\"]")])
  (check-equal? code exit-ok)
  (check-equal? result 2))
(let-values ([(code result) (run->json "task" "status=active")])
  (check-equal? code exit-ok)
  (check-equal? (hash-ref result "title") "active"))

;; Unit results print as null.
(let-values ([(code text) (run "quit")])
  (check-equal? code exit-ok)
  (check-equal? (string-trim text) "null"))

;; Operation failures: exit 1 with the structured error.
(let-values ([(code result) (run->json "reject")])
  (check-equal? code exit-operation-error)
  (check-equal? (hash-ref (hash-ref result "error") "code") "denied")
  (check-equal? (hash-ref (hash-ref (hash-ref result "error") "data") "why")
                "test"))

;; Invalid arguments are usage errors: exit 2.
(define (usage-code . arguments)
  (define-values (code _) (apply run arguments))
  code)
; A missing required parameter is an argument error of the operation, not a usage error.
(check-equal? (usage-code "greet") exit-operation-error)
(check-equal? (usage-code "greet" "name=1" "loud=maybe") exit-usage-error)
(check-equal? (usage-code "greet" "nope=1") exit-usage-error)
(check-equal? (usage-code "greet" "plain") exit-usage-error)
(check-equal? (usage-code "greet" "--nope" "1") exit-usage-error)
(check-equal? (usage-code "greet" "--name") exit-usage-error)
(check-equal? (usage-code "add" "a=1.5" "b=1") exit-usage-error)
(check-equal? (usage-code "tags" "tags=not json") exit-usage-error)
(check-equal? (usage-code "no-such-operation") exit-usage-error)
(check-equal? (usage-code "greet" "--in") exit-usage-error)
(check-equal? (usage-code "greet" "--in" "missing-file.json") exit-usage-error)

;; A usage error names the problem in JSON.
(let-values ([(code result) (run->json "no-such-operation")])
  (check-equal? (hash-ref (hash-ref result "error") "code") "usage")
  (check-equal? (hash-ref (hash-ref (hash-ref result "error") "data") "operation")
                "no-such-operation"))

;; --in reads a JSON object; key=value on the same line overrides it.
(define input-file (make-temporary-file "keel-cli-~a.json"))
(with-output-to-file input-file
  #:exists 'truncate
  (lambda () (display "{\"name\":\"From file\",\"loud\":true}")))
(let-values ([(code result) (run->json "greet" "--in" (path->string input-file))])
  (check-equal? code exit-ok)
  (check-equal? result "FROM FILE"))
(let-values ([(code result) (run->json "greet" "--in" (path->string input-file)
                                       "name=Override")])
  (check-equal? code exit-ok)
  (check-equal? result "OVERRIDE"))
(delete-file input-file)
