# Logbook Git Commit Conventions

Use `{prefix}: {message}` for the commit subject. Use a lowercase prefix and put one space after the colon. Write the message as a short English phrase that starts with a capitalized imperative verb. Omit the trailing period. Aim for 72 characters or fewer, including the prefix.

```text
feat: Add strength training and optimize heatmaps
```

## Choosing a Prefix

Choose the prefix that reflects the primary purpose of the commit.

| Prefix | Use for | Example |
| --- | --- | --- |
| `feat` | Add or extend a user-facing feature | `feat: Add post-workout check-ins` |
| `fix` | Correct a bug, crash, or regression | `fix: Use the correct date for overnight check-ins` |
| `perf` | Improve responsiveness or reduce memory use or rendering cost | `perf: Draw only visible heatmap cells` |
| `refactor` | Restructure code while preserving observable behavior | `refactor: Share check-in editors across views` |
| `docs` | Update documentation or usage instructions | `docs: Document training backup compatibility` |
| `test` | Add or correct tests as a standalone change | `test: Cover heatmap date navigation` |
| `build` | Change dependencies, build settings, or packaging | `build: Update Xcode target settings` |
| `ci` | Change continuous integration workflows | `ci: Run Swift tests on macOS` |
| `chore` | Perform routine repository maintenance | `chore: Update ignore rules` |
| `revert` | Undo an earlier commit | `revert: Remove the new heatmap renderer` |

## Commit Body

The body is optional. Separate it from the subject with a blank line. Use it to explain the reason for the change, its user-visible effects, or compatibility considerations. When a change affects data migration, backup formats, or restore behavior, describe what is affected. To link a related issue, add a reference such as `Refs #123` at the end of the body.

## Splitting Commits

- Give each commit one purpose that can be reviewed and reverted independently.
- Include the tests, assets, and project configuration that a feature requires in the same `feat` commit.
- Put a performance improvement in its own commit when it can be verified and reverted independently. For example, use `feat: Add strength training` for the feature and `perf: Optimize heatmap rendering` for the standalone rendering change.

## Release Versioning

Bump the user-visible version when preparing a release. Choose the bump from all changes since the previous release and apply the highest level that fits. Routine development commits keep the current version.

| Bump | Use for | Example |
| --- | --- | --- |
| Patch | Backward-compatible fixes and performance improvements | `0.1.0` → `0.1.1` |
| Minor | Backward-compatible features or substantial user-facing improvements. During `0.x`, also use a minor bump for breaking changes. | `0.1.1` → `0.2.0` |
| Major | The first stable release or a breaking change once `1.0.0` has shipped, such as dropping support for an existing backup format | `0.2.0` → `1.0.0` or `1.4.2` → `2.0.0` |

Use `MAJOR.MINOR.PATCH`. Reset the patch to zero when bumping the minor version, and reset both the minor and patch to zero when bumping the major version. Describe breaking changes and any migration steps in the commit body.

Set `MARKETING_VERSION` to the new version in both the Debug and Release configurations of the Logbook target in `Logbook.xcodeproj/project.pbxproj`. Increment `CURRENT_PROJECT_VERSION` by one for each build prepared for distribution and keep it in sync across both configurations. The build number continues to increase across version bumps. [Xcode build settings reference](https://developer.apple.com/documentation/xcode/build-settings-reference)

Put the version bump in a dedicated commit such as `chore: Bump version to 0.2.0`. For a tagged release, use the corresponding `vMAJOR.MINOR.PATCH` tag, such as `v0.2.0`, on the release commit.
