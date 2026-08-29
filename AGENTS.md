# Agent working agreement

Work in one narrow behaviour at a time.

1. Read the current issue or deliverable and the relevant implementation path.
2. Write or update a focused test before production code.
3. Run the focused test and confirm it fails for the intended missing behaviour.
4. Add the smallest implementation that makes it pass.
5. Run the focused test and the relevant surrounding suite.
6. Refactor only while tests remain green.
7. Update user-facing docs and `CHANGELOG.md` in the same slice.

Do not claim TDD without reporting the red failure and green result. Do not broaden a slice with speculative abstractions. Preserve unrelated work, including the existing `Terrable Testing` Bruno collection.

Floci integration tests must inspect deployed resources through an independent AWS CLI/SDK or invoke them over HTTP. Assertions based only on Terraform state are insufficient.

Every pull request must update `CHANGELOG.md` with concise bullets covering its features, fixes, and other notable changes. Batch entries beneath a `## DD/MM/YYYY` heading using UK date format, reuse the existing heading when multiple changes share a date, and keep the newest date first. Write entries for module users and contributors rather than copying commit messages.
