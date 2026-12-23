#lang racket/base

;; A command line over an operation table:
;;
;;   prog --help                         list operations
;;   prog <operation> --help             show one operation's parameters
;;   prog <operation> key=value ...      call with typed arguments
;;   prog <operation> --key value ...   the same call in flag form
;;   prog <operation> --in file.json     call with a JSON object (or "-" for stdin)
;;
;; Output is always JSON on stdout: the result on success, or
;; {"error":{"code","message","data"}} on failure. Exit codes: 0 success,
;; 1 the operation failed, 2 the command line was wrong. Arguments typed as
;; Int64, Float64 and Bool parse from their literal text; String arguments
;; are taken literally; every other type is read as JSON text. Both argument
;; spellings mean the same thing: `key=value`, `--key value` and `--key=value`.

(require racket/port
         racket/string
         "error.rkt"
         "json.rkt"
         "operation.rkt"
         "schema.rkt"
         "value.rkt")

(provide exit-ok
         exit-operation-error
         exit-usage-error
         operations-cli)

(define exit-ok 0)
(define exit-operation-error 1)
(define exit-usage-error 2)

(define (usage-error message . entries)
  (make-app-error "usage" message (apply hash entries)))

(define (write-error out error)
  (write-app-json (hash "error" (hash "code" (app-error-code error)
                                      "message" (app-error-message error)
                                      "data" (app-error-data error)))
                  out)
  (newline out))

(define (program-listing table program version)
  (hash "program" program
        "version" version
        "operations" (operation-table->app-value table)))

(define (parse-json-text text)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (json-string->app-value text)))

;; Literal parsing follows the declared type so `title=Hello` needs no
;; quoting. Returns an app-value or an app-error.
(define (parse-literal type text)
  (cond
    [(equal? type Int64)
     (define number (string->number text))
     (if (exact-integer? number) number (usage-error "expected an integer" "text" text))]
    [(equal? type Float64)
     (define number (string->number text))
     (if (real? number)
         (exact->inexact number)
         (usage-error "expected a number" "text" text))]
    [(equal? type Bool)
     (cond
       [(string-ci=? text "true") #t]
       [(string-ci=? text "false") #f]
       [else (usage-error "expected true or false" "text" text)])]
    [(equal? type String) text]
    [(or (equal? type Bytes) (equal? type Null) (equal? type Unit))
     (usage-error "this parameter type cannot be given on the command line; use --in")]
    [(reference-type? type)
     ;; Enum values read as bare words; records read as JSON.
     (define parsed (parse-json-text text))
     (if (hash? parsed) parsed text)]
    [(reference-type? type)
     ;; Enum values read as bare words; records read as JSON text.
     (define parsed (parse-json-text text))
     (if (hash? parsed) parsed text)]
    [else
     (define parsed (parse-json-text text))
     (if parsed parsed (usage-error "expected JSON text" "text" text))]))

;; An optional parameter parses like its element type; absence is handled by
;; the operation layer.
(define (unwrap-optional type)
  (if (optional-type? type) (optional-type-element type) type))

;; Reads a JSON object from a file path or "-" for stdin. Returns a map or
;; an app-error.
(define (read-json-input source)
  (cond
    [(string=? source "-") (read-input-port (current-input-port))]
    [(not (file-exists? source)) (usage-error "--in file does not exist" "path" source)]
    [else (call-with-input-file source read-input-port)]))

(define (read-input-port in)
  (define loaded (with-handlers ([exn:fail? (lambda (_) #f)]) (read-app-json in)))
  (cond
    [(not loaded) (usage-error "--in must hold valid JSON")]
    [(not (hash? loaded)) (usage-error "--in must hold a JSON object")]
    [else loaded]))

(define (hash-merge base extra)
  ;; Keys from `extra` replace keys in `base`; both are canonical maps.
  (for/fold ([merged base]) ([(key value) (in-hash extra)])
    (hash-set merged key value)))

;; Returns the input map or an app-error.
(define (parse-arguments operation arguments)
  (define parameters
    (for/hash ([parameter (in-list (schema-command-parameters (operation-command operation)))])
      (values (schema-parameter-name parameter) parameter)))
  ;; Parses one `key text` pair into `input`; an unknown key or a bad
  ;; literal comes back as an app-error.
  (define (with-parameter input key text)
    (define parameter (hash-ref parameters key #f))
    (cond
      [(not parameter) (usage-error "unknown parameter" "parameter" key)]
      [else
       (define parsed (parse-literal (unwrap-optional (schema-parameter-type parameter))
                                     text))
       (if (app-error? parsed)
           parsed
           (hash-set input key parsed))]))
  (let loop ([rest arguments] [input (hash)])
    (cond
      [(null? rest) input]
      [(string=? (car rest) "--in")
       (if (or (null? (cdr rest)) (not (string? (cadr rest))))
           (usage-error "--in needs a file path or -")
           (let ([loaded (read-json-input (cadr rest))])
             (if (app-error? loaded)
                 loaded
                 (loop (cddr rest) (hash-merge input loaded)))))]
      ;; Flag spelling: `--key=value` or `--key value`.
      [(string-prefix? (car rest) "--")
       (define split (string-split (substring (car rest) 2) "=" #:trim? #f))
       (cond
         [(or (< (length split) 2) (string=? (car split) ""))
          (if (or (null? (cdr rest)) (not (string? (cadr rest))))
              (usage-error "~a needs a value" "argument" (car rest))
              (let ([next (with-parameter input (car split) (cadr rest))])
                (if (app-error? next)
                    next
                    (loop (cddr rest) next))))]
         [else
          (let ([next (with-parameter input (car split) (string-join (cdr split) "="))])
            (if (app-error? next)
                next
                (loop (cdr rest) next)))])]
      [else
       (define argument (car rest))
       (define split (string-split argument "=" #:trim? #f))
       (if (or (< (length split) 2) (string=? (car split) ""))
           (usage-error "expected key=value or --in file" "argument" argument)
           (let ([next (with-parameter input (car split) (string-join (cdr split) "="))])
             (if (app-error? next)
                 next
                 (loop (cdr rest) next))))])))

(define (operations-cli table
                       argv
                       #:program program
                       #:version [version ""]
                       #:out [out (current-output-port)])
  ;; Runs one command line against `table`, writes JSON to `out` and returns
  ;; the exit code. The caller decides whether to exit.
  (define arguments (if (vector? argv) (vector->list argv) argv))
  (define (show-operation operation)
    (write-app-json (operation->app-value operation) out)
    (newline out)
    exit-ok)
  (define (show-error error)
    (write-error out error))
  (cond
    [(or (null? arguments) (member (car arguments) '("--help" "-h")))
     (write-app-json (program-listing table program version) out)
     (newline out)
     exit-ok]
    [else
     (define name (car arguments))
     (define operation (lookup-operation table name))
     (cond
       [(not operation)
        (show-error (usage-error "unknown operation"
                                 "operation" name
                                 "known" (operation-table-names table)))
        exit-usage-error]
       [(member "--help" (cdr arguments))
        (show-operation operation)]
       [else
        (define input (parse-arguments operation (cdr arguments)))
        (cond
          [(app-error? input)
           (show-error input)
           exit-usage-error]
          [else
           (define result (call-operation table name input))
           (if (call-result-ok? result)
               (begin
                 (write-app-json (call-result-value result) out)
                 (newline out)
                 exit-ok)
               (begin
                 (show-error (call-result-value result))
                 exit-operation-error))])])]))
