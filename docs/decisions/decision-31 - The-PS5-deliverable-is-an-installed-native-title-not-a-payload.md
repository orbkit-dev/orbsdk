---
id: decision-31
title: 'The PS5 deliverable is an installed native title, not a payload'
date: '2026-12-29 10:36'
status: accepted
---
## Context

A PS5 program can reach the console in two ways: as an installed title with a fake-signed executable,
or as an ELF sent to a payload loader. The two differ in the process they run in, its rights, its start
path and its access to the screen, so the crt, the packaging and the measurements depend on the choice.

## Decision

orbsdk delivers an installed native title. An ELF sent to a loader is used only as a probe.

The alternative was the payload. It is the shorter way to a first running program, and there is an
existing SDK for it. It was declined because the products are applications that a user installs and
launches, and a measurement taken in a loader's process does not describe a title's.

## Consequences

Nothing is delivered until gate G3 passes, and G3 depends on a jailbreak that supports fake-signed
native executables on the console's firmware, 13.60. This repository does not control that.

**What would reverse this:** gate G3 failing, that is, a fake-signed native title built by orbsdk not
running on the console.
