# Explain that shape fields cannot declare defaults

**Status:** Open
**Systems:** Contract compiler
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2026-12-30

A shape field declared as `confirm: bool = false` failed in the prebuilt compiler at `94b8671`. The message was “expected end of line, found `=`; `==` compares, and only a statement assigns.” The field was declared without an initializer and the source now supplies the default. It took one compiler pass to correct.

The diagnostic could name the unsupported shape-field default and point to the source or constructor that supplies the field.
