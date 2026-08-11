# Shaw Keys assets — copied from the external/shaw-keys submodule into the web
# docroot so the daemon serves them at /shaw-keys/... The submodule is the
# source of truth; this dir is generated and gitignored.
# Stamp files gate idempotent copies on submodule changes (mirrors shave).

SK_SRC := external/shaw-keys

SK_SITE_DEST := $(SRC_SITE)/shaw-keys

# stage.sh bakes $(FONT_URL) into the staged CSS, so the value is part of what
# the stamp attests — not just the library source. Naming the stamp after the
# URL is what makes a switch rebuild: staging with /fonts and then installing
# with the production origin finds no stamp for that URL and restages, where a
# fixed name would look up to date and ship the local URL to production.
SK_FONT_URL_TAG = $(shell printf '%s' '$(FONT_URL)' | shasum | cut -c1-12)
SK_SITE_STAMP = $(SK_SITE_DEST)/.stamp-$(SK_FONT_URL_TAG)

.PHONY: shaw-keys
shaw-keys: $(SK_SITE_STAMP)

# The stamp's own directory ($(@D)) is the dest, so the recipe is independent of
# which docroot it stages. Add a docroot by repeating the pattern rule below with
# its own target: a multi-target pattern rule is a GROUPED rule, one invocation
# for all targets, so a shared rule would stage whichever docroot make happened
# to match and silently skip the others.
define sk-stage-docroot
	@test -d $(SK_SRC) || { \
		echo "Error: $(SK_SRC) not found. Run 'git submodule update --init external/shaw-keys' first."; \
		exit 1; \
	}
	$(SK_SRC)/tools/stage.sh --font-url $(FONT_URL) $(@D)
	@rm -f $(@D)/.stamp $(@D)/.stamp-*
	@touch $@
endef

$(SK_SITE_DEST)/.stamp-%: $(SK_SRC)/shaw-keys.js
	$(sk-stage-docroot)
