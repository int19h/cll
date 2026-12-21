book_chapters := $(wildcard chapters/*.xml)
chapters ?= $(book_chapters)
# Keep the caller's order and report missing files through Make prerequisites.
selected_chapters := $(foreach chapter,$(chapters),$(or $(wildcard $(chapter)),$(chapter)))
chapter_args := $(foreach chapter,$(selected_chapters),"$(chapter)")
ifeq ($(origin builddir),undefined)
builddir := $(CURDIR)/build
endif
export PYTHONDONTWRITEBYTECODE := 1
xsl_base = $(builddir)/xml/docbook-xsl-1.78.1
epubnavdir = $(abspath $(builddir))/epub-nav

# Folder variables reach deletes, so check them at parse time, before any
# recipe runs (issue #271). The checkout is $(CURDIR), make's working
# folder, never the caller-supplied PWD; the two must agree. Every folder
# is resolved with realpath first, so a build folder linked to the
# checkout, its parent, the home folder, or a source folder inside the
# checkout is caught, while the supported link from build/ to a separate
# folder (for example on /build) keeps working. A resolved folder must
# not be /, the home folder, the checkout, or a folder above the
# checkout, must not point into the source tree, and must lie in or under
# the resolved build folder (including build/coverage).
# copydir and covcopydir are archive folders and are usually outside the
# build folder: name one only together with ALLOW_OUTSIDE_COPYDIR=yes (which
# cll_build sets when -a or -A names an archive folder) or
# ALLOW_OUTSIDE_BUILDDIR=yes. Only ALLOW_OUTSIDE_BUILDDIR=yes allows builddir
# itself to lie outside the resolved build folder, and any builddir lexically
# under build/ (such as build/coverage) must still resolve inside the build
# folder with no link escaping or pointing back to build/. The /, home,
# checkout and above-the-checkout refusals apply even then. An empty copydir or
# covcopydir means "no archive folder", as before. Internal names use
# override, so a command-line assignment cannot replace the guard's own
# calculations.
override SAFE_RM_TREE := scripts/safe-rm-tree.sh
override _owned_dir_helper := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))/cll-owned-dir.sh
override _reject_words = $(if $(filter 1,$(words $(2))),,$(error $(1) must be exactly one folder, not "$(2)"))$(if $(findstring ',$(2)),$(error $(1) must not contain a single quote: $(2)),)
ifeq ($(strip $(builddir)),)
$(error builddir is empty; give builddir=<the checkout build folder> or leave it unset)
endif
$(call _reject_words,PWD,$(PWD))
$(call _reject_words,CURDIR,$(CURDIR))
$(call _reject_words,builddir,$(builddir))
$(call _reject_words,epubnavdir,$(epubnavdir))
ifneq ($(strip $(copydir)),)
$(call _reject_words,copydir,$(copydir))
endif
ifneq ($(strip $(covcopydir)),)
$(call _reject_words,covcopydir,$(covcopydir))
endif
ifneq ($(strip $(HOME)),)
$(call _reject_words,HOME,$(HOME))
endif
override _checkout_r := $(shell realpath -m -- '$(CURDIR)')
override _pwd_r := $(shell realpath -m -- '$(PWD)')
ifneq ($(_pwd_r),$(_checkout_r))
$(error PWD ($(PWD)) does not match the working folder ($(CURDIR)); run make from the checkout root)
endif
override _home_r := $(if $(strip $(HOME)),$(shell realpath -m -- '$(HOME)'),)
override _defbuild_r := $(shell realpath -m -- '$(CURDIR)/build')
override _builddir_input := $(if $(filter /%,$(builddir)),$(builddir),$(CURDIR)/$(builddir))
override _builddir_lex := $(shell realpath -m -s -- '$(_builddir_input)')
override _builddir_r := $(shell realpath -m -- '$(builddir)')
override _epubnavdir_r := $(shell realpath -m -- '$(epubnavdir)')
override _copydir_r := $(if $(strip $(copydir)),$(shell realpath -m -- '$(copydir)'),)
override _covcopydir_r := $(if $(strip $(covcopydir)),$(shell realpath -m -- '$(covcopydir)'),)
override _reject_forbidden = $(if $(filter / $(_home_r) $(_checkout_r),$(2)),$(error $(1) resolves to /, the home folder, or the checkout itself: $(2)),$(if $(filter $(2)/%,$(_checkout_r)),$(error $(1) resolves to a folder above the checkout: $(2)),))
override _reject_outside = $(if $(filter $(_defbuild_r) $(_defbuild_r)/%,$(2)),,$(if $(filter yes,$(ALLOW_OUTSIDE_BUILDDIR)),,$(error $(1) is outside the resolved build folder: $(2); set ALLOW_OUTSIDE_BUILDDIR=yes to allow it)))
override _reject_outside_copy = $(if $(filter $(_defbuild_r) $(_defbuild_r)/%,$(2)),,$(if $(filter yes,$(ALLOW_OUTSIDE_COPYDIR) $(ALLOW_OUTSIDE_BUILDDIR)),,$(error $(1) is outside the resolved build folder: $(2); set ALLOW_OUTSIDE_COPYDIR=yes to allow it)))
override _reject_resolved = $(call _reject_words,$(1),$(2))$(if $(findstring *,$(2))$(findstring ?,$(2))$(findstring [,$(2)),$(error $(1) resolves to a folder with a glob character: $(2)),)
override _reject_source_tree = $(if $(filter $(_checkout_r)/%,$(2)),$(if $(filter $(_defbuild_r) $(_defbuild_r)/%,$(2)),,$(error $(1) points into the source tree: $(2))),)
$(call _reject_resolved,the checkout,$(_checkout_r))
ifneq ($(strip $(HOME)),)
$(call _reject_resolved,the home folder,$(_home_r))
endif
$(call _reject_resolved,the build folder,$(_defbuild_r))
$(call _reject_resolved,builddir,$(_builddir_lex))
$(call _reject_resolved,builddir,$(_builddir_r))
$(call _reject_resolved,epubnavdir,$(_epubnavdir_r))
ifneq ($(strip $(copydir)),)
$(call _reject_resolved,copydir,$(_copydir_r))
endif
ifneq ($(strip $(covcopydir)),)
$(call _reject_resolved,covcopydir,$(_covcopydir_r))
endif
$(call _reject_forbidden,the build folder ($(CURDIR)/build),$(_defbuild_r))
ifneq ($(filter $(_checkout_r)/%,$(_defbuild_r)),)
ifneq ($(_defbuild_r),$(_checkout_r)/build)
$(error the build folder link points into the source tree: $(_defbuild_r))
endif
endif
ifneq ($(filter $(_checkout_r)/build/%,$(_builddir_lex)),)
override _builddir_sub := $(patsubst $(_checkout_r)/build/%,%,$(_builddir_lex))
ifneq ($(_builddir_r),$(_defbuild_r)/$(_builddir_sub))
$(error builddir under build/ resolves outside $(_defbuild_r)/$(_builddir_sub): $(_builddir_r))
endif
endif
ifneq ($(filter $(_defbuild_r)/%,$(_builddir_lex)),)
override _builddir_defsub := $(patsubst $(_defbuild_r)/%,%,$(_builddir_lex))
ifneq ($(_builddir_r),$(_defbuild_r)/$(_builddir_defsub))
$(error builddir under $(_defbuild_r)/ resolves outside $(_defbuild_r)/$(_builddir_defsub): $(_builddir_r))
endif
endif
$(call _reject_forbidden,builddir,$(_builddir_r))
$(call _reject_source_tree,builddir,$(_builddir_r))
$(call _reject_outside,builddir,$(_builddir_r))
$(call _reject_forbidden,epubnavdir,$(_epubnavdir_r))
$(call _reject_source_tree,epubnavdir,$(_epubnavdir_r))
ifeq ($(filter $(_builddir_r)/%,$(_epubnavdir_r)),)
ifneq ($(ALLOW_OUTSIDE_BUILDDIR),yes)
$(error epubnavdir is outside the resolved builddir: $(_epubnavdir_r); set ALLOW_OUTSIDE_BUILDDIR=yes to allow it)
endif
endif
ifneq ($(strip $(copydir)),)
$(call _reject_forbidden,copydir,$(_copydir_r))
$(call _reject_source_tree,copydir,$(_copydir_r))
$(call _reject_outside_copy,copydir,$(_copydir_r))
endif
ifneq ($(strip $(covcopydir)),)
$(call _reject_forbidden,covcopydir,$(_covcopydir_r))
$(call _reject_source_tree,covcopydir,$(_covcopydir_r))
$(call _reject_outside_copy,covcopydir,$(_covcopydir_r))
endif

SHELL=/bin/bash -o pipefail

# Files a recipe reads or copies into the rendered tree. A later edit must
# rebuild the same output a clean build would produce.
dtd_files := $(shell find dtd -type f | LC_ALL=C sort)
# Dry runs can refer to stylesheets that have yet to be unpacked.
resolved_paths = $(foreach path,$(1),$(or $(realpath $(path)),$(abspath $(path))))
# merge.sh uses the last -s/-t option to select the glossary mode.
fast_glossary_flag := $(if $(filter %t,$(lastword $(filter -s% -t%,$(test)))),-t)
# Partial, coverage and fast-glossary builds may lack formulas or card data.
ifeq ($(fast_glossary_flag),)
ifeq ($(sort $(call resolved_paths,$(selected_chapters))),$(sort $(call resolved_paths,$(book_chapters))))
mathml_checker := scripts/check-mathml-output.py
endif
endif

html_copied_files := $(shell find assets -path assets/fonts/drakono -prune -o -type f -print | LC_ALL=C sort)
pdf_copied_files := $(shell find assets/css assets/fonts assets/media -type f ! -path 'assets/css/word-cards.css' ! -path 'assets/css/theme.css' ! -path 'assets/css/forced-colors.css' ! -path 'assets/css/reading-bar.css' ! -path 'assets/media/examples/*' ! -path 'assets/media/vreji/*' | LC_ALL=C sort)
epub_copied_files := $(shell find assets/fonts assets/media -type f ! -path 'assets/media/examples/*' ! -path 'assets/media/vreji/*' | LC_ALL=C sort)

.PHONY: all
all: xhtml_chapters xhtml_sections xhtml_nochunks pdf epub html_check

# clean and realclean walk only builddir (which defaults to build/ and also
# covers nested build folders such as build/coverage/), resolved with realpath,
# checked at the top of this file, and quoted here so a name cannot split into
# words or expand as a glob. find gets no -L, so a link inside a build folder
# is neither followed nor matched by -type f, and names move through -print0,
# so a file name with a space cannot split into another path.
.PHONY: clean
clean:
	# Keep downloaded tools and unpacked DocBook XSL. realclean still removes them.
	if [ -d "$(_builddir_r)" ]; then \
	  "$(_owned_dir_helper)" clean-root "$(_builddir_r)" || exit $$?; \
	  while IFS= read -r -d '' reg; do \
	    "$(_owned_dir_helper)" clean-root "$$(dirname -- "$$reg")" || exit $$?; \
	  done < <(find "$(_builddir_r)" -mindepth 2 -type d -name .cll-owned -print0); \
	  find "$(_builddir_r)" \( -type d \( -name weasyprint-tools -o -name glossary-mathjax -o -path '*/tools/epubcheck' -o -path '*/tools/vnu' -o -path '*/xml/docbook-xsl-1.78.1' \) -prune \) -o \! -name 'jbovlaste*.xml' -type f -print0 | xargs -0 -r rm -f -- || exit $$?; \
	fi

.PHONY: realclean
realclean: clean
	if [ -d "$(_builddir_r)" ]; then \
	  find "$(_builddir_r)" \( -type f -o -type l \) -print0 | xargs -0 -r rm -f -- || exit $$?; \
	  find "$(_builddir_r)" -depth -mindepth 1 -type d -empty -print0 | xargs -0 -r rmdir -- || exit $$?; \
	fi

#*******
# Basic prep
#*******

# Track build choices alongside file prerequisites. Keep the input record's
# timestamp on a repeat build, and invalidate its outputs when a choice changes.
define record_build_inputs
@mkdir -p "$(@D)"
@{ $(1); } > "$@.tmp" || { rm -f "$@.tmp"; exit 1; }
@cmp -s "$@.tmp" "$@" && rm -f "$@.tmp" || mv "$@.tmp" "$@"
endef

docbook_xsl_stamp = $(xsl_base)/.cll-prepared
docbook_xsl_drivers = $(xsl_base)/xhtml5/docbook.xsl $(xsl_base)/xhtml5/chunk.xsl $(xsl_base)/xhtml/autoidx.xsl
docbook_xsl_zip = $(or $(wildcard xml/docbook-xsl-1.78.1.zip),$(wildcard $(builddir)/docbook-xsl-1.78.1.zip))
docbook_xsl_inputs = scripts/prepare-docbook-xsl.sh scripts/check-build-subdir.sh scripts/docbook-index-language.rb $(docbook_xsl_zip)

$(docbook_xsl_stamp): $(docbook_xsl_inputs)
	scripts/prepare-docbook-xsl.sh --quiet-if-ready "$(builddir)"

$(docbook_xsl_drivers): | $(docbook_xsl_stamp)
	@test -f "$@" || scripts/prepare-docbook-xsl.sh --quiet-if-ready "$(builddir)"

.PHONY: build_inputs_force
$(builddir)/build-metadata: build_inputs_force
	$(call record_build_inputs,scripts/build-version.sh && date +%Y-%m-%d && \
	  printf 'merge-options=%s\nmathml-check=%s\n' "$(strip $(test))" "$(mathml_checker)" && \
	  printf 'chapter=%s\n' $(chapter_args))

mathjax_inputs := scripts/mathjax_packages.rb scripts/mathjax_require.cjs scripts/glossary-mathml.cjs scripts/mathml-signs.cjs scripts/weasyprint/mathjax.cjs scripts/weasyprint/package.json scripts/weasyprint/package-lock.json
glossary_math_inputs := scripts/glossary_mathml.rb scripts/inline_math.rb $(mathjax_inputs) dtd/mathml3.dtd dtd/mathml3-qname.mod dtd/htmlmathml-f.ent
$(builddir)/cll.xml: $(selected_chapters) scripts/docbook-index-language.rb scripts/sync-build-xml.sh xml/iso-pub.ent xml/identity.xsl xml/docbook2html_config_common.xsl scripts/update_jbovlaste_xml.sh scripts/generate_glossary.rb scripts/util.rb scripts/header.xml scripts/merge.sh .env dictionary/all_words.xml assets/scripts/sance-next.js $(glossary_math_inputs) $(builddir)/build-metadata
	regenerator --include-runtime $(PWD)/assets/scripts/sance-next.js > $(builddir)/sance.js
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/dtd"
	scripts/sync-build-xml.sh "$(PWD)/xml" "$(builddir)/xml"
	cp -pr $(PWD)/dtd $(builddir)/
	scripts/merge.sh -b "$(builddir)" $(test) $(chapter_args)

$(builddir)/cll_processed_xhtml.xml: $(builddir)/cll.xml scripts/xml_preprocess.rb scripts/gloss-cells.rb scripts/inline_math.rb scripts/util.rb scripts/header.xml xml/iso-pub.ent $(dtd_files)
	ruby scripts/xml_preprocess.rb $(builddir)/cll.xml >$(builddir)/cll_processed_xhtml.xml 2>$(builddir)/xml_preprocess.out || (tail $(builddir)/xml_preprocess.out && false)

#*******
# XHTML, with various chunk sizes
#*******
# Name the various chunking targets
.PHONY: xhtml_chapters xhtml_sections xhtml_nochunks
xhtml_chapters: $(builddir)/xhtml_chapter_chunks.done
xhtml_chapters: xsl_file = $(xsl_base)/xhtml5/chunk.xsl

xhtml_sections: $(builddir)/xhtml_section_chunks.done
xhtml_sections: xsl_file = $(xsl_base)/xhtml5/chunk.xsl

xhtml_nochunks: nochunks = -nochunks
xhtml_nochunks: xsl_file = $(xsl_base)/xhtml5/docbook.xsl
xhtml_nochunks: $(builddir)/xhtml_no_chunks.done

# Chapter and section file targets name their stylesheet directly, so a
# direct entry still has one. The one-page driver stays on xhtml_nochunks.
# The site build replaces that public assignment, and a copy here would
# hide the replacement. html_check builds through the public targets.
$(builddir)/xhtml_chapter_chunks.done: xsl_file = $(xsl_base)/xhtml5/chunk.xsl
$(builddir)/xhtml_section_chunks.done: xsl_file = $(xsl_base)/xhtml5/chunk.xsl
# Allow up to 0.75 MB for the width control and at least 15% for book growth.
$(builddir)/xhtml_section_chunks.done: offline_budget = --budget 28000000
$(builddir)/xhtml_no_chunks.done: nochunks = -nochunks

# Archive on every request, including when the rendered files are current.
xhtml_chapters xhtml_sections xhtml_nochunks:
ifdef copydir
	mkdir -p "$(copydir)"
	$(SAFE_RM_TREE) --root "$(copydir)" "$(copydir)/cll-$(notdir $(basename $<))"
	cp -pr "$(basename $<)" "$(copydir)/cll-$(notdir $(basename $<))"
	# A service worker keeps old pages in the browser. That is unhelpful when testing.
	rm -f "$(copydir)/cll-$(notdir $(basename $<))/sw.js"
endif

$(builddir)/words-data.js: $(builddir)/cll.xml scripts/word_cards.rb scripts/glossary_definition.rb
	$(if $(fast_glossary_flag),printf '%s\n' 'window.CLL_WORDS = {};',ruby scripts/word_cards.rb "$<") > "$@.tmp" && mv "$@.tmp" "$@"

# Do the actual chunking work.
# offline=no skips sw.js. Any other value writes it.
# cll_build does not forward arguments to make. Pass the variable in the environment:
#   offline=no ./cll_build -n -T xhtml_nochunks
# The Pages comparison build substitutes its own driver for docbook.xsl.
# Only the book's normal drivers enable preview tags. With them, the chapter
# and section forms, which load sance.js, also mark the recorded examples.
# Link-preview image for the online book (issue #576). og_image_url, or
# CLL_OG_IMAGE_URL in the environment, gives the absolute address of the
# square preview PNG. Empty (the default) writes no og:image tag, so the
# HTML archive cll-<version>-html.tar.gz stays relocatable with no
# deployment (Pages) address; the reading bar's source-repository link
# is part of the book and stays. The Pages deploy sets its own address
# when it assembles the site; it never rebuilds the archive.
# book_source_url, or CLL_BOOK_SOURCE_URL, overrides the repository
# that the reading bar links to as the book source.
og_image_url ?=
book_source_url ?=
effective_og_image_url = $(if $(strip $(og_image_url)),$(strip $(og_image_url)),$(strip $(CLL_OG_IMAGE_URL)))
# With no explicit setting, GitHub Actions builds link to the repository
# that runs the workflow, whichever entry point builds the HTML.
effective_book_source_url = $(if $(strip $(book_source_url)),$(strip $(book_source_url)),$(if $(strip $(CLL_BOOK_SOURCE_URL)),$(strip $(CLL_BOOK_SOURCE_URL)),$(if $(strip $(GITHUB_REPOSITORY)),$(if $(strip $(GITHUB_SERVER_URL)),$(strip $(GITHUB_SERVER_URL)),https://github.com)/$(strip $(GITHUB_REPOSITORY)))))
book_xhtml_drivers = $(xsl_base)/xhtml5/chunk.xsl $(xsl_base)/xhtml5/docbook.xsl
comparison_xhtml_drivers = xml/docbook2html_diff.xsl $(builddir)/xml/docbook2html_diff.xsl
xhtml_driver = $(call resolved_paths,$(xsl_file))
xmlto_xsl_file = $(if $(filter $(_checkout_r)/xml/%,$(xhtml_driver)),$(patsubst $(_checkout_r)/xml/%,$(builddir)/xml/%,$(xhtml_driver)),$(xsl_file))
xhtml_checker = $(if $(filter $(call resolved_paths,$(comparison_xhtml_drivers)),$(xhtml_driver)),,$(mathml_checker))
# Interlinear examples that wrap (issue #443). The comparison pages keep
# their examples plain: the comparison marks change text inside the cells.
interlinear_edition = $(if $(filter $(call resolved_paths,$(comparison_xhtml_drivers)),$(xhtml_driver)),plain,online)
interlinear_inputs := scripts/interlinear_reflow.rb scripts/interlinear_reflow_css.rb $(addprefix assets/fonts/linux-libertine/,LinLibertine_R.otf LinLibertine_RI.otf LinLibertine_RB.otf LinLibertine_RBI.otf) assets/fonts/libertinus-math/LibertinusMath-Regular.otf
$(addprefix $(builddir)/xhtml_,$(addsuffix _chunks.driver,chapter section no)): build_inputs_force
	$(call record_build_inputs,printf '%s\n' "$(xhtml_driver)" "$(xhtml_checker)" "owned-dir-v2" "$(effective_og_image_url)" "$(effective_book_source_url)")

$(builddir)/xhtml_%_chunks.done: $(builddir)/words-data.js scripts/sync-build-xml.sh xml/docbook2html_config_%_chunks.xsl xml/docbook2html_config_common.xsl xml/docbook2html_config_headings.xsl $(builddir)/cll_processed_xhtml.xml xml/docbook2html_config_xhtml.xsl xml/docbook2html_reading_bar.xsl assets/css/master.css scripts/xhtml_postprocess_offline.rb scripts/sw.template.js assets/scripts/offline.js scripts/xhtml_postprocess_cleanup.sh scripts/xhtml_postprocess_cleanup_file.rb scripts/html_large_text_breaks.rb scripts/html_table_spans.rb scripts/html_format.rb scripts/html_whitespace_guard.rb scripts/html_stylesheet_scan.rb scripts/html_link_previews.rb scripts/html_example_audio.rb scripts/example-recordings.tsv scripts/util.rb xml/iso-pub.ent $(html_copied_files) $(mathml_checker) $(builddir)/xhtml_%_chunks.driver $(interlinear_inputs) $(docbook_xsl_stamp) | $(docbook_xsl_drivers)
	rm -f "$@"
	scripts/sync-build-xml.sh "$(PWD)/xml" "$(builddir)/xml"
	# Unchecked clear of fixed Makefile HTML output folder predates ownership checks (issue #532).
	scripts/cll-owned-dir.sh remove-unchecked --root "$(builddir)" "$(builddir)/xhtml_$*_chunks"
	scripts/cll-owned-dir.sh create --root "$(builddir)" --label "HTML build folder" --write-owner scripts/Makefile "$(builddir)/xhtml_$*_chunks"
	xmlto -m xml/docbook2html_config_$*_chunks.xsl $(if $(effective_book_source_url),--stringparam book.source.url=$(effective_book_source_url)) -x $(xmlto_xsl_file) -o $(builddir)/xhtml_$*_chunks/ xhtml$(nochunks) $(builddir)/cll_processed_xhtml.xml 2>&1 | grep -v 'No localization exists'
# Handle the no-chunk case; can't figure out how to set the
# name of the output file, so move it to index.html
	test -f $(builddir)/xhtml_$*_chunks/index.html || mv $(builddir)/xhtml_$*_chunks/cll_processed_xhtml.html $(builddir)/xhtml_$*_chunks/index.html
	cat assets/css/master.css assets/css/reading.css assets/css/html-math-font.css assets/css/html-layout.css > $(builddir)/xhtml_$*_chunks/final.css
	cp -pr $(PWD)/assets $(builddir)/xhtml_$*_chunks/
	$(SAFE_RM_TREE) --root "$(builddir)/xhtml_$*_chunks" "$(builddir)/xhtml_$*_chunks/assets/fonts/drakono"
	rm -f $(builddir)/xhtml_$*_chunks/assets/fonts/libertinus-math/LibertinusMath-Regular.otf
	cp -avr $(builddir)/sance.js $(builddir)/xhtml_$*_chunks/assets/scripts/sance.js
	cp $(builddir)/words-data.js $(builddir)/xhtml_$*_chunks/assets/scripts/words-data.js
	CLL_INTERLINEAR=$(interlinear_edition) \
	CLL_LARGE_TEXT_BREAKS=yes \
	CLL_OG_IMAGE_URL='$(effective_og_image_url)' \
	CLL_EXAMPLE_AUDIO=$(if $(filter $(call resolved_paths,$(book_xhtml_drivers)),$(xhtml_driver)),$(if $(filter no,$*),no,yes),no) \
	CLL_LINK_PREVIEWS=$(if $(filter $(call resolved_paths,$(book_xhtml_drivers)),$(xhtml_driver)),yes,no) scripts/xhtml_postprocess_cleanup.sh $(builddir)/xhtml_$*_chunks/
	$(if $(filter online,$(interlinear_edition)),ruby scripts/interlinear_reflow_css.rb online $(builddir)/xhtml_$*_chunks)
# Comparison pages include annotations and can include deleted text.
	$(if $(xhtml_checker),python3 $(xhtml_checker) --expect-cards "$(builddir)/xhtml_$*_chunks")
ifneq ($(offline),no)
	scripts/xhtml_postprocess_offline.rb $(offline_budget) $(builddir)/xhtml_$*_chunks/ scripts/sw.template.js
endif
	touch $(builddir)/xhtml_$*_chunks.done


#*******
# ConTeXt PDF (opt-in; the default PDF and release targets still use Prince)
#*******
.PHONY: pdf_context
pdf_context: $(builddir)/cll-context.pdf
ifdef copydir
	mkdir -p "$(copydir)"
	cp "$(builddir)/cll-context.pdf" "$(copydir)/cll-context.pdf"
endif

$(builddir)/cll-context.pdf: $(builddir)/cll_processed_xhtml.xml scripts/docbook_to_context.rb scripts/status_labels.rb scripts/build_context.sh scripts/context_assets.py assets/context/cll-layout.tex $(dtd_files) $(shell find assets/fonts assets/media -type f)
	bash scripts/build_context.sh "$(builddir)"

#*******
# Prince PDF
#*******
.PHONY: pdf
pdf: $(builddir)/pdf.done
ifdef copydir
	mkdir -p $(copydir)
	cp $(builddir)/cll.pdf $(copydir)/cll.pdf
endif
$(builddir)/pdf.done: $(builddir)/cll_processed_xhtml.xml xml/docbook2html_config_prince.xsl xml/docbook2html_config_common.xsl xml/docbook2html_config_headings.xsl assets/css/master.css assets/css/prince.css scripts/xhtml_postprocess_cleanup.sh scripts/xhtml_postprocess_cleanup_file.rb scripts/html_table_spans.rb scripts/html_format.rb scripts/html_whitespace_guard.rb scripts/html_stylesheet_scan.rb scripts/util.rb scripts/header.xml scripts/xml_prince_postprocess.rb scripts/prince_check_margins.js scripts/prince_shave_index.js scripts/prince_check_index.js xml/iso-pub.ent $(pdf_copied_files) $(mathml_checker) $(docbook_xsl_stamp) | $(docbook_xsl_drivers)
	rm -f "$@"
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/pdf"
	mkdir -p $(builddir)/pdf
	cat assets/css/master.css assets/css/reading.css assets/css/print-epub-math-font.css assets/css/prince.css > $(builddir)/pdf/final.css
	
	cp -pr $(PWD)/assets $(builddir)/pdf/
	rm -f "$(builddir)/pdf/assets/css/word-cards.css" "$(builddir)/pdf/assets/css/theme.css" "$(builddir)/pdf/assets/css/forced-colors.css" "$(builddir)/pdf/assets/css/reading-bar.css"
	$(SAFE_RM_TREE) --root "$(builddir)/pdf" "$(builddir)/pdf/assets/scripts"
	$(SAFE_RM_TREE) --root "$(builddir)/pdf" "$(builddir)/pdf/assets/media/examples"
	$(SAFE_RM_TREE) --root "$(builddir)/pdf" "$(builddir)/pdf/assets/media/vreji"
	
	xmlto -m xml/docbook2html_config_prince.xsl -o $(builddir)/pdf/ -x $(xsl_base)/xhtml5/docbook.xsl xhtml-nochunks $(builddir)/cll_processed_xhtml.xml 2>&1 | grep -v 'No localization exists'
	CLL_HTML_FORMAT=none scripts/xhtml_postprocess_cleanup.sh $(builddir)/pdf/
	ruby scripts/xml_prince_postprocess.rb $(builddir)/pdf/cll_processed_xhtml.html >$(builddir)/pdf/cll_processed_xhtml_pdf.html 2>$(builddir)/xml_prince_postprocess.out
	
	$(if $(mathml_checker),python3 $(mathml_checker) "$(builddir)/pdf/cll_processed_xhtml_pdf.html")
	prince -vvv --script=scripts/prince_check_margins.js --script=scripts/prince_shave_index.js --script=scripts/prince_check_index.js $(builddir)/pdf/cll_processed_xhtml_pdf.html -o $(builddir)/cll.pdf
	touch $(builddir)/pdf.done

#*******
# Optional WeasyPrint PDF, with static MathJax CommonHTML
#*******
WEASYPRINT_PYTHON = $(if $(CLL_WEASYPRINT_PYTHON),$(CLL_WEASYPRINT_PYTHON),$(builddir)/weasyprint-tools/venv/bin/python)
WEASYPRINT_ASSETS = $(wildcard assets/fonts/* assets/fonts/linux-libertine/* assets/media/*.png assets/media/*.gif assets/media/*.svg)
.PHONY: pdf_weasyprint
pdf_weasyprint: $(builddir)/cll-weasyprint.pdf
ifdef copydir
	mkdir -p $(copydir)
	cp $(builddir)/cll-weasyprint.pdf $(copydir)/cll-weasyprint.pdf
endif

# The renderer writes its HTML working copy to $(builddir)/weasyprint-work/,
# outside this folder, because the cleanup below parses this folder as XML.
# Remove a working copy left here by an older renderer so that build
# folders from before that move rebuild instead of failing in the cleanup.
$(builddir)/weasyprint/cll_processed_xhtml_pdf.html: $(builddir)/cll_processed_xhtml.xml xml/docbook2html_config_prince.xsl xml/docbook2html_config_common.xsl xml/docbook2html_config_headings.xsl scripts/xml_prince_postprocess.rb scripts/xhtml_postprocess_cleanup.sh scripts/xhtml_postprocess_cleanup_file.rb scripts/html_table_spans.rb scripts/html_format.rb scripts/html_whitespace_guard.rb scripts/html_stylesheet_scan.rb scripts/util.rb scripts/header.xml assets/css/master.css assets/css/reading.css assets/css/print-epub-math-font.css xml/iso-pub.ent $(dtd_files) $(WEASYPRINT_ASSETS) $(mathml_checker) $(docbook_xsl_stamp) | $(docbook_xsl_drivers)
	mkdir -p $(builddir)/weasyprint
	rm -f $(builddir)/weasyprint/cll-weasyprint.html
	cp -pr $(PWD)/assets $(builddir)/weasyprint/
	rm -f "$(builddir)/weasyprint/assets/css/word-cards.css" "$(builddir)/weasyprint/assets/scripts/word-cards.js" "$(builddir)/weasyprint/assets/css/theme.css" "$(builddir)/weasyprint/assets/scripts/theme.js" "$(builddir)/weasyprint/assets/css/forced-colors.css" "$(builddir)/weasyprint/assets/css/reading-bar.css"
	cat assets/css/master.css assets/css/reading.css assets/css/print-epub-math-font.css > $(builddir)/weasyprint/final.css
	xmlto -m xml/docbook2html_config_prince.xsl -o $(builddir)/weasyprint/ -x $(xsl_base)/xhtml5/docbook.xsl xhtml-nochunks $(builddir)/cll_processed_xhtml.xml 2>&1 | grep -v 'No localization exists'
	CLL_HTML_FORMAT=none scripts/xhtml_postprocess_cleanup.sh $(builddir)/weasyprint/
	ruby scripts/xml_prince_postprocess.rb $(builddir)/weasyprint/cll_processed_xhtml.html >$@.tmp
	$(if $(mathml_checker),python3 $(mathml_checker) "$@.tmp" || { rm -f "$@.tmp"; exit 1; })
	mv $@.tmp $@

$(builddir)/cll-weasyprint.pdf: $(builddir)/weasyprint/cll_processed_xhtml_pdf.html assets/css/weasyprint.css scripts/weasyprint/render.py $(mathjax_inputs) scripts/weasyprint/requirements.txt
	cp assets/css/weasyprint.css $(builddir)/weasyprint/weasyprint.css
	PYTHONDONTWRITEBYTECODE=1 $(WEASYPRINT_PYTHON) scripts/weasyprint/render.py $< $@ --build-dir "$(abspath $(builddir))"

#*******
# Typst PDF (optional; the default PDF target remains Prince)
#*******
.PHONY: pdf_typst typst
pdf_typst: $(builddir)/cll-typst.pdf
ifdef copydir
	mkdir -p "$(copydir)"
	cp "$(builddir)/cll-typst.pdf" "$(copydir)/cll-typst.pdf"
endif
typst: pdf_typst

$(builddir)/cll-typst.pdf: $(builddir)/cll_processed_xhtml.xml scripts/docbook_to_typst.rb scripts/status_labels.rb scripts/build_pdf_typst.sh typst/book.typ $(dtd_files) $(wildcard assets/fonts/*.otf assets/fonts/linux-libertine/*.otf assets/media/*.png assets/media/*.gif assets/media/*.svg)
	TYPST_ALLOW_MISSING_REFS=$(if $(test),1,0) scripts/build_pdf_typst.sh "$(builddir)"

#*******
# EPUB
#*******
# Three ePub files (issue #443). cll.epub, the default, joins the printed
# lines of a split example, as the online HTML does. cll-tables.epub, the
# table ePub, keeps each printed line of an example a table of its own, so
# that a reader that scales a wide table down, such as Kindle, keeps the
# text larger. cll-ruby.epub, the ruby ePub, shows each example that it
# can as ruby, each gloss over its word.
.PHONY: epub epub_tables epub_ruby
epub: $(builddir)/cll.epub
ifdef copydir
	mkdir -p $(copydir)
	cp $(builddir)/cll.epub $(copydir)/cll.epub
endif

epub_tables: $(builddir)/cll-tables.epub
ifdef copydir
	mkdir -p $(copydir)
	cp $(builddir)/cll-tables.epub $(copydir)/cll-tables.epub
endif

epub_ruby: $(builddir)/cll-ruby.epub
ifdef copydir
	mkdir -p $(copydir)
	cp $(builddir)/cll-ruby.epub $(copydir)/cll-ruby.epub
endif

# All packages copy this PNG, even when Make builds the formats in parallel.
epub_cover_fonts := $(addprefix assets/fonts/linux-libertine/,LinLibertine_R.otf LinLibertine_RB.otf LinLibertine_RI.otf LinLibertine_RBI.otf) assets/fonts/drakono/unicode-drakono.otf
$(builddir)/epub-cover.png: .env scripts/build_epub.sh scripts/epub_branding.rb epub/cover-fonts.conf $(epub_cover_fonts)
	CLL_EPUB_BUILD_DIR="$(abspath $(builddir))" scripts/build_epub.sh "$(PWD)" --cover

epub_package_inputs := $(builddir)/epub-xhtml/index.html $(builddir)/epub-cover.png scripts/build_epub.sh scripts/epub_css.py scripts/epub_fonts.py scripts/epub-font-requirements.txt scripts/install-epub-font-tools.sh scripts/epub_pages.rb scripts/epub_glossary.rb scripts/glossary_definition.rb scripts/epub_diagrams.rb scripts/check_epub_nav.rb scripts/epub_branding.rb scripts/run-epubcheck.sh scripts/install-epubcheck.sh .env epub/mimetype epub/* epub/META-INF/container.xml $(mathml_checker)

$(builddir)/cll.epub: $(epub_package_inputs)
	CLL_EPUB_BUILD_DIR="$(abspath $(builddir))" scripts/build_epub.sh "$(PWD)"
	mv $(builddir)/cll.epub $(builddir)/cll.tmp.epub
	ruby scripts/check_epub_nav.rb $(builddir)/epub $(builddir)/epub-nav/spine.txt "$$(grep '^TITLE=' .env | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$$//')"
	$(if $(mathml_checker),python3 $(mathml_checker) --epub-source "$(builddir)/epub-xhtml" --expect-glossary "$(builddir)/cll.tmp.epub")
	scripts/run-epubcheck.sh $(builddir)/cll.tmp.epub
# Warnings stay in the log. An error stops the build before this move.
	mv $(builddir)/cll.tmp.epub $(builddir)/cll.epub

$(builddir)/cll-tables.epub: $(patsubst $(builddir)/epub-xhtml/%,$(builddir)/epub-tables-xhtml/%,$(epub_package_inputs))
	CLL_EPUB_BUILD_DIR="$(abspath $(builddir))" scripts/build_epub.sh "$(PWD)" --tables
	mv $(builddir)/cll-tables.epub $(builddir)/cll-tables.tmp.epub
	ruby scripts/check_epub_nav.rb $(builddir)/epub-tables $(builddir)/epub-nav/spine.txt "$$(grep '^TITLE=' .env | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$$//')"
	$(if $(mathml_checker),python3 $(mathml_checker) --epub-source "$(builddir)/epub-tables-xhtml" --expect-glossary "$(builddir)/cll-tables.tmp.epub")
	scripts/run-epubcheck.sh $(builddir)/cll-tables.tmp.epub
# Warnings stay in the log. An error stops the build before this move.
	mv $(builddir)/cll-tables.tmp.epub $(builddir)/cll-tables.epub

$(builddir)/cll-ruby.epub: $(patsubst $(builddir)/epub-xhtml/%,$(builddir)/epub-ruby-xhtml/%,$(epub_package_inputs))
	CLL_EPUB_BUILD_DIR="$(abspath $(builddir))" scripts/build_epub.sh "$(PWD)" --ruby
	mv $(builddir)/cll-ruby.epub $(builddir)/cll-ruby.tmp.epub
	ruby scripts/check_epub_nav.rb $(builddir)/epub-ruby $(builddir)/epub-nav/spine.txt "$$(grep '^TITLE=' .env | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$$//')"
	$(if $(mathml_checker),python3 $(mathml_checker) --epub-source "$(builddir)/epub-ruby-xhtml" --expect-glossary "$(builddir)/cll-ruby.tmp.epub")
	scripts/run-epubcheck.sh $(builddir)/cll-ruby.tmp.epub
# Warnings stay in the log. An error stops the build before this move.
	mv $(builddir)/cll-ruby.tmp.epub $(builddir)/cll-ruby.epub

# Note that the epub doesn't rely on the PDF, but rather on the HTML
# that is used to build the PDF, but it amounts to the same thing
# for requirements here.
# The navigation document and the page list are written beside the pages.
# xmlto copies only *.*htm* out of its temporary directory, and a relative
# path would be resolved against that directory (issue #208).
# epubnavdir is defined and checked at the top of this file.
# One xmlto run of the DocBook stylesheets writes the pages of the ePub
# files to epub-source.
# Each file then gets its own copy, which the HTML cleanup finishes:
# epub-xhtml joins the split examples, epub-tables-xhtml does not, and
# epub-ruby-xhtml joins and turns the examples that it can into ruby.

$(builddir)/epub-source/index.html: $(builddir)/cll_processed_xhtml.xml xml/docbook2html_config_common.xsl xml/docbook2html_config_headings.xsl xml/docbook2html_config_epub.xsl assets/css/master.css assets/css/reading.css assets/css/print-epub-math-font.css xml/iso-pub.ent $(dtd_files) $(epub_copied_files) $(docbook_xsl_stamp) | $(docbook_xsl_drivers)
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/epub-source" "$(epubnavdir)"
	mkdir -p $(builddir)/epub-source/ $(epubnavdir)/
	xmlto -m xml/docbook2html_config_epub.xsl --stringparam cll.epub.nav.file=$(epubnavdir)/toc.xhtml --stringparam generate.manifest=1 --stringparam manifest=$(epubnavdir)/spine.txt -o $(builddir)/epub-source/ -x $(xsl_base)/xhtml5/chunk.xsl xhtml $(builddir)/cll_processed_xhtml.xml 2>&1 | grep -v 'No localization exists'
	test -s $(epubnavdir)/toc.xhtml
	test -s $(epubnavdir)/spine.txt
	cat assets/css/master.css assets/css/reading.css assets/css/print-epub-math-font.css > $(builddir)/epub-source/final.css
	cp -pr $(PWD)/assets $(builddir)/epub-source/
	$(SAFE_RM_TREE) --root "$(builddir)/epub-source" "$(builddir)/epub-source/assets/css"
	$(SAFE_RM_TREE) --root "$(builddir)/epub-source" "$(builddir)/epub-source/assets/scripts"
	$(SAFE_RM_TREE) --root "$(builddir)/epub-source" "$(builddir)/epub-source/assets/media/examples"
	$(SAFE_RM_TREE) --root "$(builddir)/epub-source" "$(builddir)/epub-source/assets/media/vreji"

epub_cleanup_inputs := $(builddir)/epub-source/index.html scripts/xhtml_postprocess_cleanup.sh scripts/xhtml_postprocess_cleanup_file.rb scripts/html_table_spans.rb scripts/html_format.rb scripts/html_whitespace_guard.rb scripts/html_stylesheet_scan.rb scripts/util.rb $(interlinear_inputs)

$(builddir)/epub-xhtml/index.html: $(epub_cleanup_inputs)
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/epub-xhtml"
	cp -pr $(builddir)/epub-source $(builddir)/epub-xhtml
	CLL_INTERLINEAR=epub scripts/xhtml_postprocess_cleanup.sh $(builddir)/epub-xhtml/
	ruby scripts/interlinear_reflow_css.rb epub $(builddir)/epub-xhtml

$(builddir)/epub-tables-xhtml/index.html: $(epub_cleanup_inputs)
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/epub-tables-xhtml"
	cp -pr $(builddir)/epub-source $(builddir)/epub-tables-xhtml
	CLL_INTERLINEAR=epub-tables scripts/xhtml_postprocess_cleanup.sh $(builddir)/epub-tables-xhtml/
	ruby scripts/interlinear_reflow_css.rb epub $(builddir)/epub-tables-xhtml

$(builddir)/epub-ruby-xhtml/index.html: $(epub_cleanup_inputs)
	$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/epub-ruby-xhtml"
	cp -pr $(builddir)/epub-source $(builddir)/epub-ruby-xhtml
	CLL_INTERLINEAR=epub-ruby scripts/xhtml_postprocess_cleanup.sh $(builddir)/epub-ruby-xhtml/
	ruby scripts/interlinear_reflow_css.rb epub $(builddir)/epub-ruby-xhtml

#*******
# HTML5 contract and the Nu Html Checker. Not part of the chunk recipe:
# the site build runs that recipe and does not need the validator.
#*******
.PHONY: html_check
html_check: xhtml_nochunks xhtml_sections
	scripts/run-html-check.sh "$(builddir)"

#*******
# Testing
#*******
.PHONY: coverage
coverage: clean xhtml_nochunks pdf
ifneq ($(covcopydir),)
	mkdir -p $(covcopydir)
	cp $(builddir)/cll.pdf $(covcopydir)/cll.pdf
	$(SAFE_RM_TREE) --root "$(covcopydir)" "$(covcopydir)/cll-xhtml_no_chunks"
	cp -pr $(builddir)/xhtml_no_chunks $(covcopydir)/cll-xhtml_no_chunks
	# A service worker keeps old pages in the browser. That is unhelpful when testing.
	rm -f "$(covcopydir)/cll-xhtml_no_chunks/sw.js"
endif
