AGENTS.md
Project Overview
This repository contains an open-source, native macOS image editor inspired by Paint.NET.

The primary product goal is a polished, intuitive image editor with predictable interactions and reliable image manipulation. The project is also intended to demonstrate strong software engineering practices.

Prioritize interaction quality, correctness, maintainability, and a native macOS experience over feature count.
Product priorities
- Predictable, intuitive selection and transformation behavior.
- Smooth image manipulation.
- Correct handling of image pixels and coordinate systems.
- A clean, modular architecture.
- Automated tests and reliable CI.
- Native macOS conventions and accessibility where practical.
Paint.NET is the main UX reference. A key motivation is improving on frustrating selection behavior found in alternatives such as Pinta.
Technology and Platform
- Language: Swift
- UI: SwiftUI
- Native drawing and interaction: AppKit
- Tests: XCTest
- IDE/build system: Xcode
- Version control: Git and GitHub
- CI: GitHub Actions
This is a native macOS application.

Do not introduce a backend, database, Docker, external services, or third-party dependencies unless a concrete requirement justifies them. Prefer native Apple frameworks.
Working Agreement
Work incrementally. The developer prefers one focused task at a time, with precise instructions and an opportunity to implement and verify each change before proceeding.

For each task:
1. Inspect the relevant existing code before proposing changes.
2. Explain the purpose of the change briefly.
3. Identify the exact file or files involved.
4. Give precise insertion or replacement instructions.
5. Keep the change focused on the current task.
6. Have the responsible Codex agent run the focused automated tests for the change and report the actual command and result. Defer the full suite until the final review stage below.
7. For UI or interaction changes, ask the developer to perform the manual checks automation cannot cover, and wait for their report before treating the feature as verified.
Do not provide a large roadmap when the current task is small. Do not make unrelated changes while implementing a feature.

When asked to modify code directly, inspect surrounding implementation and tests first. Preserve existing behavior unless the task explicitly changes it.
Engineering Principles
- Maintain separation of concerns.
- Keep types and methods focused on a clear responsibility.
- Prefer small, cohesive components over oversized view or controller types.
- Keep geometry and domain logic independent of rendering where practical.
- Avoid duplicated calculations and business logic.
- Validate inputs at component boundaries.
- Handle invalid states safely and predictably.
- Avoid force unwraps unless safety is demonstrable and documented.
- Use descriptive names and consistent Swift conventions.
- Avoid premature abstractions, but refactor when duplication or complexity warrants it.
- Do not add dependencies without explaining the need and tradeoffs.
- Do not silently change project settings, deployment targets, build configuration, or project-file formats.
When reviewing code, be candid and technically precise. Identify defects and architectural risks rather than approving code merely to be encouraging.
Test-Driven Development
Use a test-first workflow whenever practical:
1. Define the expected behavior and relevant edge cases.
2. Add or update a focused XCTest.
3. Run the test and confirm it fails for the expected reason when testing new behavior.
4. Implement the smallest change that satisfies the test.
5. Run the focused test or closely related test group after implementation. This is the automated test loop during implementation; do not run the full suite on each iteration.
6. For UI or interaction changes, have the developer manually verify the feature after focused tests pass.
7. After manual verification, the reviewer runs the full test suite once and reviews the final diff. The reviewer reports the exact command and actual result. If the full suite fails, return to focused implementation and repeat the final full-suite check after the fix and any needed manual recheck.
Never claim that a test or build passes unless there is actual test/build output or the developer confirms it.

Tests should cover normal behavior, boundary conditions, and invalid input where relevant. Avoid tests that merely duplicate implementation details.
Test organization
Keep tests in the ImageEditorTests target. Prefer one test file per production component or closely related responsibility, for example:
- SelectionGeometryTests.swift
- SelectionTests.swift
- SelectionManagerTests.swift
- ImageDocumentTests.swift
- ImageLoaderTests.swift
- ImageDocumentControllerTests.swift
- ImageDisplayGeometryTests.swift
Before creating a test file, inspect the existing test organization. Do not duplicate test classes or leave the same tests in both an old and a new file. If reorganizing tests, move the existing tests and verify the complete suite afterward.
Test documentation
- Give each test class a short documentation comment describing what it tests.
- Use descriptive test method names that state the behavior being verified.
- Add method documentation when it clarifies the behavior or setup.
- Do not add comments that simply repeat obvious assertions.
Documentation Standards
Documentation is part of the definition of done.

Use Swift documentation comments (///) for:
- Types: explain their responsibility and role.
- Methods: explain purpose and document parameters and return values when useful.
- Non-obvious algorithms: explain the reasoning or important constraints.
Do not add comments to every property or obvious line of code. Prefer clear naming and simple implementation over explanatory noise.

When adding or substantially changing a component, update its documentation in the same change.
Architecture and Coordinate-System Rules
Keep these responsibilities distinct:
- Document and file-loading logic: opening, validating, and managing image documents.
- Image-space geometry: dimensions and positions expressed in the image's coordinate system.
- Display geometry: mapping image coordinates to the displayed image rectangle and canvas coordinates.
- Rendering: drawing the image, selection outline, handles, and canvas.
- Interaction: interpreting pointer and keyboard input and coordinating editing operations.
- Selection state: representing and manipulating selection geometry.
Image and canvas coordinates
Do not assume image-pixel coordinates and AppKit view coordinates are interchangeable.

Before implementing selection manipulation:
- Establish and document the coordinate convention for each system.
- Account for image display scale and image placement within the canvas.
- Explicitly handle vertical-axis orientation differences where required.
- Reject or deliberately clamp pointer positions outside the displayed image, according to the tool's intended behavior.
- Keep persistent selection geometry in image coordinates where appropriate.
- Convert to canvas coordinates for rendering and convert pointer positions back to image coordinates for editing.
- Test conversion in both directions, including boundaries, letterboxing, and different image scales.
Avoid duplicating display-scale calculations in views. Reuse the established display-geometry component.
Documentation and UX Expectations
The editor should behave consistently and predictably. Do not implement a control merely because it is easy to add; define its interaction behavior first.

For selection functionality, keep these concepts distinct:
1. Creating a selection boundary.
2. Moving the selection boundary.
3. Resizing the selection boundary.
4. Moving or transforming the actual pixels inside a selection.
Do not conflate selection-boundary manipulation with pixel manipulation. They should be separate operations with clear user feedback.

Aspect-ratio locking during selection resizing is an important product requirement. Preserve it in future design decisions.
Git and CI
Use focused commits that represent coherent milestones.

Before recommending a commit:
1. Review the changed files and diff.
2. Run the relevant tests.
3. Run the full test suite when appropriate.
4. Confirm the build succeeds.
5. Check CI status when the change has been pushed.
Use clear, imperative commit messages that describe the change.

Do not commit user-specific Xcode state, including xcuserdata or *.xcuserstate.

Do not alter the existing GitHub Actions workflow or Xcode project configuration without a clear reason. Inspect the current repository configuration first.
Current Project Context

ADDIOTNAL RULE: Whenever relevant progress has been made, tell me to push the changes to gitbhut and give me a good commit message. DO NOT COMMIT FOR ME I WILL DO THIS.

Multi-agent feature workflow
For feature work, the main Codex agent coordinates these project agents in order:
1. `feature_test_designer` defines user-visible behavior, acceptance criteria, and edge cases, then adds or updates focused XCTest files. It must not edit production code.
2. `feature_test_designer` runs the focused tests after authoring them and reports the command and actual result, including whether a new-behavior test fails for the expected reason. Do not wait for the developer to run automated tests at this checkpoint.
3. `implementer` makes the smallest production-code change that satisfies the agreed criteria and tests. It must not edit tests unless the developer explicitly asks to revise them.
4. `implementer` runs only the focused tests or closely related test group needed for the feature and reports the exact command and result. A focused `xcodebuild test` is sufficient to compile the app and test targets; do not run the full suite or a redundant standalone build during ordinary iteration.
5. For UI and interaction behavior, the main agent asks the developer to manually verify the feature and waits for the report before final review.
6. After manual verification, `reviewer` runs the full test suite once and performs a read-only review of the final diff. It reports the exact full-suite command and result, plus actionable findings with file and symbol references. It does not edit files.
7. If review finds an issue or the full suite fails, send the change back to the implementer for a focused fix. Repeat manual verification when the fix changes user-visible behavior, then have the reviewer rerun the full suite and review the updated diff.

Do not run the test designer, implementer, and reviewer concurrently on the same feature. The main agent owns feature scope, user communication, resolving disagreements, manual verification requests, and final summary. All existing project rules still apply to each agent. Never commit; after relevant progress, tell the developer to push and provide a suitable commit message.
