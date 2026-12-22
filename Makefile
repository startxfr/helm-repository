# ------------------------------------------------------------------------------
# helm-repository Makefile: the single public entry point of the tooling.
#
# Usage:
#   make <target> [CHART=<name>] [VERSION=x.y.z] [DESC="..."] [GROUP=all|core|cluster|example|chaos]
#
# Every target runs .tools/run with ONE fixed verb. The parameters (CHART, VERSION, DESC, GROUP, REF, CHARTS, DRY_RUN) reach it through
# the environment, never inside a recipe line that a shell would parse, and .tools/run checks each of them against an allow-list pattern
# before it does anything. This file holds no logic and no variable of .tools/config.
# All targets that target a single chart require CHART=. INTERACTIVE=false (default) skips every prompt.
# ------------------------------------------------------------------------------

# --- The command line and the environment are checked first ---------------------------------------------------------------------------------
# make gives a command-line variable the last word and, on its own, would expand and export it. So, before anything else:
#   - the file that make reads is this one: MAKEFILE_LIST, whose last word builds the path of .tools/run, must be make's own (origin "file");
#   - the list of parameters is `override`: neither the command line (PARAMETERS=..., PARAMETERS+=...) nor `make -e` can extend it;
#   - the shell of the recipes, the default goal and the extra prerequisites are fixed with `override` for the same reason;
#   - a variable given on the command line must be one of the parameters: RUN=..., SHELL=..., .SHELLFLAGS=..., need=... or any other name
#     stops make. So does any variable of the environment that `make -e` lets override this file (origin "environment override"), and so
#     do a MAKEFILES variable and an --eval option. LIMIT: make reads the --eval text, the files of MAKEFILES and the operators `!=` and
#     `:=` of a command-line variable BEFORE this file, so a $(shell ...) in them has already run when the check stops make. For those
#     forms the control is the permission rules of .claude/settings.json, not this file;
#   - MAKECMDGOALS is defined by make: a value of that name in the environment would win and be expanded by the `need` macro, so it stops make,
#     and `need` reads it with $(value ...), which never expands;
#   - the parameters are stored raw (`override X := $(value X)`): a value such as DESC='$(shell id)' is never expanded by make, and the
#     checks of .tools/run refuse its dollar sign;
#   - no implicit rule can rebuild this file (`.SUFFIXES:`, `-r`, `Makefile: ;`): it is the anchor of the entry point.
ifneq ($(origin MAKEFILE_LIST),file)
$(error MAKEFILE_LIST was not set by make: refused)
endif
override THIS := $(abspath $(lastword $(MAKEFILE_LIST)))
override PARAMETERS := CHART VERSION DESC GROUP REF CHARTS LINE DRY_RUN INTERACTIVE RELEASE_ALL RELEASE_ALLOW_PATHS RELEASE_UNSIGNED_TAG \
                       RELEASE_CONFIRM_S3_DELETE RELEASE_CONFIRM_S3_PUSH INDEX_ALLOW_REMOVE FORCE_DELETE
ifneq ($(strip $(MAKEFILES)),)
$(error MAKEFILES is set: refused)
endif
ifeq ($(origin MAKECMDGOALS),environment)
$(error MAKECMDGOALS comes from the environment: refused)
endif
ifneq ($(filter --eval%,$(MAKEFLAGS)),)
$(error --eval is refused)
endif
$(foreach v,$(.VARIABLES),$(if $(findstring environment override,$(origin $(v))),$(error '$(v)' comes from the environment and overrides this Makefile (make -e): refused)))
$(foreach v,$(.VARIABLES),$(if $(filter command line,$(origin $(v))),$(if $(filter-out $(PARAMETERS),$(v)),$(error '$(v)' is not a parameter of this Makefile (parameters: $(PARAMETERS))))))
override SHELL := /bin/sh
override .SHELLFLAGS := -c
override .DEFAULT_GOAL := help
override .EXTRA_PREREQS :=
MAKEFLAGS += -r
.SUFFIXES:
$(THIS): ;
# GROUP selects the charts of a batch: a name generic enough to sit in someone's environment. A GROUP of the environment is refused: it is given on the make command line.
# LIMIT: a GROUP= definition carried by a MAKEFLAGS of the environment cannot be told from the command line (make parses both into the same command-line variable: origin
# "command line", MAKEOVERRIDES=GROUP=..., MAKEFLAGS without it), so it is not refused here. It can only select a group release, which needs VERSION (never guessed) and refuses
# the interactive mode; the control for a MAKEFLAGS that a session sets is the ask rule of .claude/settings.json.
ifeq ($(origin GROUP),environment)
$(error GROUP comes from the environment: refused, pass it on the make command line: make release-charts GROUP=<name> VERSION=<V>)
endif
$(foreach v,$(PARAMETERS),$(eval override $(v) := $$(value $(v))))

# Exported by name and by value to the recipes. A recipe line never contains $(CHART), $(DESC)... : a value with a quote, a semicolon or
# $( ) must never become shell text. The owner-only variables (RELEASE_ALLOW_PATHS, RELEASE_UNSIGNED_TAG, RELEASE_CONFIRM_S3_DELETE,
# RELEASE_CONFIRM_S3_PUSH, INDEX_ALLOW_REMOVE, FORCE_DELETE) reach the recipes only when the owner sets them for a run, and .tools/run checks their form.
export $(PARAMETERS)

override RUN := /bin/bash -p '$(dir $(THIS)).tools/run'

# $(call need,NAME) at the start of a recipe: stops with a message when the variable is empty (nothing is pasted into a shell)
override need = $(if $($(1)),,$(error $(1)= is required for 'make $(firstword $(value MAKECMDGOALS))', for example: make $(firstword $(value MAKECMDGOALS)) $(1)=<value>))

.PHONY: help \
        list version changed-charts status info \
        test lint lint-all test-all schema static conventions schema-check render-compare \
        package package-all \
        release release-charts release-close release-oneshot release-all \
        publish publish-devel publish-chart \
        archive archive-legacy \
        sync-pull sync-push stable-keep \
        history-prune history-prune-all \
        preflight postflight verify verify-tag tag-stable line-check \
        delete


# ------------------------------------------------------------------------------
# HELP
# ------------------------------------------------------------------------------

help:
	@echo ""
	@echo "helm-repository - available make targets"
	@echo ""
	@echo "  Info / discovery"
	@echo "    make list                           List all charts"
	@echo "    make version                        Print tool, oc and helm versions"
	@echo "    make info        CHART=<name>       Show chart metadata"
	@echo "    make changed-charts                 Charts changed since the last release tag, and dependents that lag"
	@echo "    make status [GROUP=] [VERSION=V]    Branch, tree, tags, next free version, changed charts by group and state, the computed waves for the base V"
	@echo ""
	@echo "  Development (per chart)"
	@echo "    make test        CHART=<name>       helm template + helm lint"
	@echo "    make lint        CHART=<name>       helm lint only"
	@echo "    make lint-all                       Lint every chart"
	@echo "    make test-all                       Template + lint every chart"
	@echo "    make schema      CHART=<name>       Regenerate values.schema.json"
	@echo "    make static                         ci-check static: schemas, docs copies, spelling, internal pins"
	@echo "    make conventions [CHARTS='a b']     ci-check conventions: README section order and coverage"
	@echo "    make schema-check                   ci-check schema: values keys missing from the schemas"
	@echo "    make render-compare REF=<tag> [CHARTS='a b']   Compare the rendered manifests of a release tag and HEAD"
	@echo "    make history-prune CHART=<name> [DRY_RUN=yes]  Prune the README History table"
	@echo "    make history-prune-all [DRY_RUN=yes]           Prune every README History table"
	@echo ""
	@echo "  Build"
	@echo "    make package     CHART=<name>       Resolve deps, sign, package (no upload)"
	@echo "    make package-all                    Package every chart"
	@echo ""
	@echo "  Release"
	@echo "    make release        CHART=<name>    Bump version, history row, upload to S3"
	@echo "                        [VERSION=x.y.z] [DESC='...']"
	@echo "    make release-charts [VERSION=x.y.z] Bump+package every changed chart, no merge/tag/push"
	@echo "                        [DESC='...'] [GROUP=all|core|cluster|example|chaos: a batch by waves, VERSION is then its base V; one run releases the lowest wave not"
	@echo "                        released yet, make publish, run it again until it says the batch is complete; .tools/repo-release is not written]"
	@echo "    make release-close  VERSION=x.y.z   Check the batch, write its HIGHEST version in .tools/repo-release, commit it"
	@echo "    make release-oneshot [VERSION=x.y.z] One go: release every chart, merge, tag and push (not the normal path)"
	@echo "                        [DESC='...']"
	@echo "    make stable-keep                    Regenerate .tools/stable-keep.txt (versions of the stable index), review, commit"
	@echo "    make publish                        Regenerate and push the stable and release-N indexes"
	@echo "    make publish-devel                  Regenerate and push the devel sub-repo"
	@echo "    make publish-chart  CHART=<name>    Release chart + publish all repos"
	@echo "    make preflight                      Read-only checks before a release"
	@echo "    make postflight                     Read-only checks of the consumer pins after a publish"
	@echo "    make verify VERSION=x.y.z [CHARTS='a b']   Read-only verification of a published release"
	@echo "    make verify-tag VERSION=x.y.z       Read-only check that the local tag is signed by the pinned key, holds its version and contains the changes of master that set it"
	@echo "    make tag-stable VERSION=x.y.z       /release-stable only: the signed tag on the tip of stable (verified; removed when a check fails); pushes nothing"
	@echo "    make line-check LINE=21             Read-only check of devel-21, master-21, stable-21: tooling and protection on GitHub and GitLab"
	@echo ""
	@echo "  Repository"
	@echo "    make archive                        Push active archive repos  (HELM_REPO_ARCHIVE_RELEASES in .tools/config)"
	@echo "    make archive-legacy                 Push legacy archive repos  (HELM_REPO_LEGACY_RELEASES in .tools/config)"
	@echo "    make sync-pull                      S3 -> local .reposync (download)"
	@echo "    make sync-push                      local .reposync -> S3: prints the plan, creates package pairs only after checks (owner: RELEASE_CONFIRM_S3_PUSH=yes)"
	@echo ""
	@echo "  Danger"
	@echo "    make delete      CHART=<name>       Release owner only: needs RELEASE_CONFIRM_S3_DELETE=yes; deletes the chart and commits, with FORCE_DELETE=yes also its S3 packages"
	@echo ""
	@echo "  Variables"
	@echo "    CHART, VERSION (x.y.z), DESC (printable ASCII, 300 characters, none of < > & backtick dollar backslash pipe brackets braces),"
	@echo "    GROUP (all|core|cluster|example|chaos), REF (git ref), CHARTS (chart names separated by spaces), DRY_RUN=yes, INTERACTIVE=false (the only value)"
	@echo ""


# ------------------------------------------------------------------------------
# INFO / DISCOVERY
# ------------------------------------------------------------------------------

list:
	@$(RUN) list

version:
	@$(RUN) version

changed-charts:
	@$(RUN) changed-charts

status:
	@$(RUN) status

info:
	@$(call need,CHART)
	@$(RUN) info


# ------------------------------------------------------------------------------
# DEVELOPMENT
# ------------------------------------------------------------------------------

test:
	@$(call need,CHART)
	@$(RUN) test

lint:
	@$(call need,CHART)
	@$(RUN) lint

lint-all:
	@$(RUN) lint-all

test-all:
	@$(RUN) test-all

schema:
	@$(call need,CHART)
	@$(RUN) schema

static:
	@$(RUN) static

conventions:
	@$(RUN) conventions

schema-check:
	@$(RUN) schema-check

render-compare:
	@$(call need,REF)
	@$(RUN) render-compare

history-prune:
	@$(call need,CHART)
	@$(RUN) history-prune

history-prune-all:
	@$(RUN) history-prune-all


# ------------------------------------------------------------------------------
# BUILD
# ------------------------------------------------------------------------------

package:
	@$(call need,CHART)
	@$(RUN) package

package-all:
	@$(RUN) package-all


# ------------------------------------------------------------------------------
# RELEASE
# ------------------------------------------------------------------------------

release:
	@$(call need,CHART)
	@$(RUN) release

release-charts:
	@$(RUN) release-charts

release-close:
	@$(call need,VERSION)
	@$(RUN) release-close

release-oneshot:
	@$(RUN) release-oneshot

# renamed: the target that merges, tags and pushes in one go is no longer called like the skill that releases every chart
release-all:
	@echo "make release-all no longer exists: use make release-charts (bump and upload, no merge), or make release-oneshot (one go: merge, tag, push)" >&2
	@exit 1

stable-keep:
	@$(RUN) stable-keep

publish:
	@$(RUN) publish

publish-devel:
	@$(RUN) publish-devel

publish-chart:
	@$(call need,CHART)
	@$(RUN) publish-chart

preflight:
	@$(RUN) preflight

postflight:
	@$(RUN) postflight

verify:
	@$(call need,VERSION)
	@$(RUN) verify

verify-tag:
	@$(call need,VERSION)
	@$(RUN) verify-tag

tag-stable:
	@$(call need,VERSION)
	@$(RUN) tag-stable

line-check:
	@$(call need,LINE)
	@$(RUN) line-check


# ------------------------------------------------------------------------------
# REPOSITORY
# ------------------------------------------------------------------------------

archive:
	@$(RUN) archive

archive-legacy:
	@$(RUN) archive-legacy

sync-pull:
	@$(RUN) sync-pull

sync-push:
	@$(RUN) sync-push


# ------------------------------------------------------------------------------
# DANGER ZONE
# ------------------------------------------------------------------------------

delete:
	@$(call need,CHART)
	@$(RUN) delete
