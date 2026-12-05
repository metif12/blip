# Blip in Y minutes

blip is a small Lisp: Racket-shaped surface, real tail calls, errors as values. Read top to bottom, then open the [tour](tour.html).

v2 uses one spelling per idea: `def`, `fn`, `car`/`cdr`, `.blip` files.

## Lisp in 60 seconds

```lisp
(+ 1 2)          ;=> 3
(* (+ 1 2) 3)    ;=> 9
42               ;=> 42
'(1 2 3)         ; quoted list
(quote (1 2 3))  ; same
```

Evaluate each item, then apply the first to the rest. A name looks up its value; an unknown name is an error.

## Literals

```lisp
42        ; int
3.14      ; float
1/3       ; rational
#\a       ; char
#t #f     ; bool (#f is the only false)
"str"     ; string
'sym      ; symbol
nil       ; absent
'()       ; empty list
[1 2 3]   ; vector
{:a 1}    ; table
@(1 2 3)  ; mutable array
@{:a 1}   ; mutable buffer
```

Only `#f` is false. `nil` = absent, `()` = empty.

## Definitions and functions

```lisp
(def x 10)
(def (add a b) (+ a b))

(map (fn [x] (* x x)) [1 2 3])   ;=> [1 4 9]
(def square (fn [x] (* x x)))

((fn [a b] (+ a b)) 1 2)         ;=> 3

(def (sum a . more) (fold + a more))
(sum 1 2 3)                      ;=> 6

; closure
(def (adder n) (fn [x] (+ x n)))
(def add10 (adder 10))
(add10 5)                        ;=> 15
```

Tail calls reuse the frame: a million-deep countdown is a loop.

## Let family

```lisp
(let ([a 1] [b 2]) (+ a b))          ; parallel
(let* ([a 1] [b (+ a 1)]) b)         ; sequential
(letrec ([even? (fn (n) (if (= n 0) #t (odd? (- n 1))))])
  (even? 10))                         ; recursive
(let x (+ 1 2) (* x 2))              ; one-binding shorthand
```

## Control flow

```lisp
(if (< n 2) n (* n (fact (- n 1))))
(unless #f (println "unless"))

(cond [(= x 1) 'one]
      [(= x 2) 'two]
      [else 'other])

(match x
  [1 'low]
  [2 'mid]
  [_ 'high])

(and 1 2 3)        ;=> 3
(or #f #f 7)       ;=> 7

(loop i 0 (< i 5) (println i))
(dotimes i 3 (println i))
(begin (println 1) (println 2) 'done)
```

## Collections

```lisp
(car '(1 2 3))              ;=> 1
(cdr '(1 2 3))              ;=> (2 3)
(cons 0 '(1))               ;=> (0 1)

(vector-ref [10 20 30] 1)   ;=> 20
(get {:a 1} :a)             ;=> 1
(put {:a 1} :b 2)           ;=> {:a 1 :b 2}
(:a {:a 1})                 ; table as function

(string-append "foo" "bar") ;=> "foobar"

(->> [1 2 3]
     (filter odd?)
     (map (fn [x] (* x x)))
     (fold + 0))              ;=> 10
```

## Pattern matching

```lisp
(match 5 [1 'one] [5 'five] [_ 'other])   ;=> five
(match '(1 2 3) [(list a b c) (+ a b c)]) ;=> 6
(match* (list 1 2) [(a b) (+ a b)])       ;=> 3
(match '(5) [(list x) #:when (odd? x) 'odd])
(let assert [(list a b) '(1 2)] (+ a b))  ;=> 3
```

## Errors as values

```lisp
(ok 42)                      ;=> (ok 42)
(err 'not-found)             ;=> (err not-found)
(unwrap-or (ok 1) 0)         ;=> 1
(map-result (ok 2) (fn [x] (* x 10)))  ;=> (ok 20)

(use (parse-in "key: value")
  (println "parsed:" r1 "=" r2))

(try (raise (error "boom"))
  #:catch [(err e) (println "caught:" (err-message e))]
  #:finally [(println "cleanup")])
```

## Structs

```lisp
(struct Point (x y))
(def p (Point 1 2))
(p.x)                        ;=> 1
(point? p)                   ;=> #t
(def q (p.y := 99))          ; immutable update
(struct Counter (n) #:mutable)
```

## Macros

Macros expand when called. Use `macex`/`macex1` to inspect.

```lisp
(defmacro my-when (test . body)
  `(if ,test (begin ,@body) (begin)))

(my-when #t (println "hi"))
```

## Modules

```lisp
(provide (struct-out Point) distance)
(require (only-in "lib/geometry.blip" Point distance))
(require (prefix-in geo: "lib/geometry.blip"))
(require "lib/text.blip")
```

File-relative resolution; each module loads once.

## Running

```sh
blip run file.blip
blip test file.blip
blip build file.blip
blip fmt file.blip
blip                  # REPL
```

## Next

- [Tour](tour.html) — the complete walk.
- [Docs](docs.html) — every page on one index.
- [API reference](api.html) — the stdlib, generated.
- [Getting started](getting-started.html) — install and first run.
