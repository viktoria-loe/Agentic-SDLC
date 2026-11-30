---
name: test-first
description: For each goal of a factory pull request, write a test that fails without the change and passes with it, before writing the code. Use from work-ticket for every goal, and whenever you change behaviour.
---

# Test first

A test earns its place by failing when the behaviour it names is broken. You are done with a goal when its test failed before your change, for the reason the criterion gives, and passes after it, with every other test still passing.

## For each goal

1. **Name the behaviour.** Take it from the acceptance criterion, in words a user would recognise: "returns 404 for an unknown order", not "calls the repository".
2. **Write the smallest test that shows it,** through the code's public interface (the endpoint, command, function or page someone uses), with the test's name stating the behaviour.
3. **Run it and watch it fail.** Read the failure: it must fail because the behaviour is missing, not because of a typo, an import or a missing fixture. Fix the test until it fails for the right reason.
4. **Write the least code that makes it pass,** then run the whole suite.
5. **Tidy** the code and the test while everything stays green, then commit.

Record the failing run and the passing run for `verify`: the command and its output, or the test's name and result.

## A test that holds up

- Assert what the code does, seen from outside, so a rewrite that keeps the behaviour keeps the test green.
- Replace only what is slow or outside the repository (network, clock, payment provider) with a fake; the code under test runs for real.
- Fix its inputs: no real time, randomness or order-dependence, so it gives the same answer every run.
- One behaviour per test, so a failure points at one thing.

## When a test does not fit

When the ticket says no tests are expected, or the change has no behaviour a test can reach (wording in a document, a configuration value), write the manual check instead: what you looked at, and what you saw. It goes under **Evidence** like a test result.
