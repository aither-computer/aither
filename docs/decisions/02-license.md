# Decision 02: the license and the terms for contributors

Date: 2026-12-19. Issue: #62. Owner: decided.

## The decision

- **License: Apache-2.0**, in place of MIT.
- **Contributors: the Developer Certificate of Origin.** Each commit is
  signed off. There is no contributor license agreement, so no one can
  relicense contributions on their own.
- **Name: a trademark policy** protects the name "aither" against a
  hosted copy that pretends to be the project. It is written separately
  (`TRADEMARKS.md`).

## Why

- **It matches the ecosystem.** Arrow, DataFusion, burn, candle, tokio
  and rustls are Apache-2.0 or dual MIT/Apache-2.0. People can move code
  between aither and the crates it is built on without notice problems.
- **The patent grant.** Apache-2.0 grants a license to the contributors'
  patents, and takes it away from anyone who sues over them. MIT has no
  patent clause. This protects users and contributors.
- **Ownership comes from the design.** aither belongs to the people
  because it is one binary that runs offline, has no account and no
  telemetry, and stores data in open formats. Without a CLA, no one,
  including the project, can take contributions private.
- **People can run it at work.** Legal teams block AGPL far more often
  than Apache-2.0. Self-hosting at work is the main way aither is used,
  so a license that blocks it works against the goal.

## The option not taken

AGPL-3.0 would oblige a company that offers a changed aither as a
network service to publish its changes. That is the strongest
protection against a hosted copy. It was not chosen, because it keeps
aither out of many companies and out of the Rust crate ecosystem. If a
hosted copy becomes a real problem, the trademark policy is the first
response.

## The switch

The repository has one author so far, so the change from MIT needs only
the owner's consent. Versions released before 2026-12-19 remain
available under MIT.
