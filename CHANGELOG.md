# Changelog

## 0.7.3 (2026-12-13)

* Fix NoMethodError on anonymous argument forwarding

## 0.7.2 (2026-12-08)

* Fix NoMethodError on beginless or endless ranges, such as `x = 1..`, `x = 1...` and `x = ..1`

## 0.7.1 (2026-12-07)

* Fix NoMethodError on empty parentheses, such as `x = ()`
* Make `AnalyzerException` inherit from `StandardError`

## 0.7.0 (2026-12-04)

* Parse Ruby with Prism instead of Ripper, drop sexp_processor
* Rename `Sexp` to `CodeAnalyzer::Node` and `sexp_type` to `node_type`
* Remove `CodeAnalyzer::Nil`, missing nodes and lookups return nil
* Require Ruby >= 3.3 and prism >= 1.9.0

## 0.5.5 (2022-01-30)

* support nil value of :assoc_new

## 0.5.4 (2022-01-30)

* support array value of :assoc_new

## 0.5.3 (2022-01-30)

* support key and value of :assoc_new
* set ruby version to 3.1.0
* move travis to github
* update README

## 0.5.2 (2020-07-01)

* Auto corrected by following Lint Ruby MagicComment
* Auto corrected by following Format Ruby Code
* Auto corrected by following Lint Ruby EmptyLine
* Fix `Sexp#line_number` on `:unary`
* Fix `Sexp#line_number` on various types
* Update Ruby versions on Travis CI (updated: 2.6.6, added: 2.7.1)
* Fix `Sexp#line_number` on `:top_const_ref`, `:dot2`, and `:dot3` types
* remove encoding: utf-8 comment

## 0.5.1 (2019-12-28)

* remove 1.9.3 compatible tests
* support :@period for to_s

## 0.5.0 (2019-12-28)

* Auto corrected by following Format Ruby Code
* fix after upgrading to ruby 2.6

## 0.4.8 (2017-07-26)

* Supports `%I()` in array_values

## 0.4.7 (2016-08-23)

* return empty array in %w(), %W(), %i()

## 0.4.6 (2016-08-07)

* Use documentation instead of nested
* Use `be true` instead of `be_true`
* Use `not_to receive` instead of `should_not_receive`
* Call check_node directly to avoid stack over flow
* use ruby 2.3.1 on travis
* fix indent

## 0.4.5 (2014-03-31)

* remove ruby version and gemset
* support :top_const_ref node to_s
* use rspec new syntax by synvert

## 0.4.4 (2014-01-06)

* run with ruby 1.9.3 and 2.0.0 on travis-ci
* qsymbols_add is available only from ruby 2.0.0
* fix typo
* add 2.1.0 on travis

## 0.4.3 (2013-09-26)

* to support %i() syntax

## 0.4.2 (2013-08-25)

* fix %W() parser

## 0.4.1 (2013-08-25)

* Specify MIT license in gemspec
* rename Sexp#block to Sexp#block_node

## 0.4.0 (2013-08-13)

* Rename :line to :line_number so as not to over-write the :line method
* use latest ruby 2.0.0

## 0.3.2 (2013-06-14)

* use ruby-version and ruby-gemset instead of rvmrc
* plain checking_visitor also checks interesting_files

## 0.3.1 (2012-12-18)

* update README
* add rake dependecy per travis suggestion
* add default rake task
* update README
* use new ruby 1.9.3
* add :if_mod and unless_mod in sexp

## 0.3.0 (2012-11-02)

* add exception_class and exception_variable for rescue node
* check empty rescue node

## 0.2.0 (2012-09-22)

* update README
* add more comments
* CheckingVisitor#warnings returns all checkers' warnings

## 0.1.1 (2012-09-17)

* support line for Sexp :massign
* support line for Sexp :opassign

## 0.1.0 (2012-09-04)

* extract from rails_best_practices
* update description, summary and homepage in gemspec
