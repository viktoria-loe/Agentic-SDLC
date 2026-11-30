# Decisions

Decision records are the rules every later agent builds by: `AGENTS.md` sends each one to `docs/architecture/` before it changes what a record covers, and the reviewer holds pull requests to them. Write them as rules an agent can follow and a reviewer can check.

## Topics

Settle each topic below in order, as one record, starting from the brief's constraints. A topic the brief makes irrelevant gets one line in the stack record saying why.

1. **Stack:** language, framework, runtime, and where it runs.
2. **Structure and layering:** the top-level folders, and what may call what.
3. **Data storage:** what is stored, where, and who may read it.
4. **Test strategy:** what is tested at which level, the test command, and what a new feature must bring.
5. **Errors and logging:** how failures surface to users and to whoever runs it; what is never logged.
6. **Authentication and access:** who signs in, how, and what each role may do.
7. **Dependencies:** how a new dependency gets in, and which are not allowed.

Grill each with two or three options and your recommendation, weighed against the brief. A question nobody can answer yet becomes a `type:spike` ticket (`file-ticket`) with the question as its problem and a written answer as its criterion; the record waits for it.

## Write each record

One file per decision, numbered in order: `docs/architecture/0001-stack.md`, `0002-structure.md`, and so on.

```markdown
# <Number>. <Decision as a short statement>

Status: accepted, <date>

## Context
<What forces the choice: the brief's constraints and needs, with links.>

## Decision
<The rules, each one line an agent can follow and a reviewer can check:
"Use <x> for <y>." "Code under src/domain/ imports nothing from src/web/.">

## Options considered
<Each option, and why it lost.>

## Consequences
<What gets easier, what gets harder, and what would make us revisit it.>

## How it is checked
<For each rule: the lint rule, test or CI check that enforces it, or "review" if none can.>
```

Words the product uses with a particular meaning go in `docs/architecture/glossary.md`, one line each: the term, what it means here, and what it is not.

## Done

The phase is done when every topic has a merged record or a filed spike, the glossary holds the terms the grilling used, and the person agrees. Records live under `docs/architecture/`, so a person merges them.
