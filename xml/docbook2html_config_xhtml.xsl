<?xml version='1.0'?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:fo="http://www.w3.org/1999/XSL/Format" xmlns:docbook="http://docbook.org/ns/docbook" xmlns="http://www.w3.org/1999/xhtml" xmlns:h="http://www.w3.org/1999/xhtml" xmlns:exsl="http://exslt.org/common" exclude-result-prefixes="fo docbook h exsl" version="1.0">

  <!-- An example's title holds only index terms and anchors, never
       visible text, so the whitespace between them in the source is
       formatting only. Drop it, so the title heading ends at the
       period of its label (docbook2html_config_common.xsl). The print
       stylesheet does not import this file and keeps the whitespace. -->
  <xsl:template match="example/title/text()[normalize-space(.) = '']"/>

  <!-- Examples and formal or informal tables already have scroll boxes. -->
  <xsl:template match="simplelist[not(@type = 'inline' or ancestor::example
                          or ancestor::table or ancestor::informaltable or ancestor::simplelist)]">
    <xsl:variable name="rendered"><xsl:apply-imports /></xsl:variable>
    <xsl:apply-templates select="exsl:node-set($rendered)/node()" mode="cll.scroll-simplelist" />
  </xsl:template>

  <!-- Keep the comparison marker outside the scroll box. -->
  <xsl:template match="h:table" mode="cll.scroll-simplelist">
    <div class="simplelist-scroll">
      <xsl:copy-of select="." />
    </div>
  </xsl:template>

  <xsl:template match="@*|node()" mode="cll.scroll-simplelist">
    <xsl:copy>
      <xsl:apply-templates select="@*|node()" mode="cll.scroll-simplelist" />
    </xsl:copy>
  </xsl:template>

  <xsl:include href="docbook2html_reading_bar.xsl"/>
  <xsl:param name="reading.bar" select="false()"/>

  <xsl:template name="user.head.content">
    <script defer="defer" src="assets/scripts/offline.js"></script>
    <link rel="stylesheet" href="assets/css/word-cards.css" />
    <script defer="defer" src="assets/scripts/word-cards.js" data-words-src="words-data.js"></script>
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <!-- The comparison drivers set show.revisionflag. -->
    <xsl:if test="$show.revisionflag = 0">
      <meta name="color-scheme" content="light dark" />
      <!-- Keep print light and use light on screen until the theme CSS applies. -->
      <style>:root { color-scheme: light; }</style>
      <script src="assets/scripts/theme.js"></script>
      <link rel="stylesheet" href="assets/css/theme.css" media="screen" />
      <link rel="stylesheet" href="assets/css/forced-colors.css" media="screen" />
      <xsl:if test="$reading.bar">
        <link rel="stylesheet" href="assets/css/reading-bar.css" media="screen"/>
        <style id="reading-print" media="print">#reading-bar, #reading-skip, #reading-end, .reading-popover { display: none !important; }</style>
      </xsl:if>
    </xsl:if>
  </xsl:template>

  <!-- Outer Headers and footers -->
  <xsl:template name="user.header.navigation"></xsl:template>

  <xsl:template name="user.footer.navigation">
    <xsl:call-template name="toc-link" />
    <xsl:call-template name="back-to-info-link" />
  </xsl:template>

  <!-- Inner Headers and footers -->
  <xsl:template name="user.header.content">
    <xsl:call-template name="toc-link" />
    <xsl:call-template name="back-to-info-link" />
    <xsl:call-template name="theme-switch" />
    <hr />
  </xsl:template>

  <xsl:template name="theme-switch">
    <xsl:if test="$show.revisionflag = 0">
      <div class="theme-switch" role="group" aria-label="Colour theme" hidden="hidden">
        <span class="theme-switch-label">Theme</span>
        <button type="button" data-theme-choice="automatic" aria-pressed="true"><span>Automatic</span></button>
        <button type="button" data-theme-choice="light" aria-pressed="false"><span>Light</span></button>
        <button type="button" data-theme-choice="dark" aria-pressed="false"><span>Dark</span></button>
      </div>
    </xsl:if>
  </xsl:template>

  <xsl:template name="user.footer.content">
    <hr />
  </xsl:template>

  <!-- ==================================================================== -->

  <!-- header; just calls my.navigation -->
  <xsl:template name="header.navigation">
    <xsl:param name="prev" select="/.." />
    <xsl:param name="next" select="/.." />
    <xsl:param name="nav.context" />

    <xsl:variable name="home" select="/*[1]" />
    <xsl:variable name="up" select="parent::*" />

    <xsl:call-template name="my.navigation">
      <xsl:with-param name="prev" select="$prev" />
      <xsl:with-param name="next" select="$next" />
      <xsl:with-param name="nav.context" select="$nav.context" />
    </xsl:call-template>
  </xsl:template>

  <!-- footer; just calls my.navigation -->
  <!-- The xhtml5 chunk wrapper calls user.footer.navigation before
       footer.navigation. The old xhtml chunk wrapper called them in the
       other order, so the footer read: navigation, table of contents,
       book-info link. Keep that order. -->
  <xsl:template name="html5.footer.navigation">
    <xsl:param name="prev" select="/.." />
    <xsl:param name="next" select="/.." />
    <xsl:param name="nav.context" />

    <xsl:variable name="content">
      <footer>
        <xsl:call-template name="footer.navigation">
          <xsl:with-param name="prev" select="$prev" />
          <xsl:with-param name="next" select="$next" />
          <xsl:with-param name="nav.context" select="$nav.context" />
        </xsl:call-template>
        <xsl:call-template name="user.footer.navigation">
          <xsl:with-param name="prev" select="$prev" />
          <xsl:with-param name="next" select="$next" />
          <xsl:with-param name="nav.context" select="$nav.context" />
        </xsl:call-template>
      </footer>
    </xsl:variable>

    <xsl:call-template name="convert.styles">
      <xsl:with-param name="content" select="$content" />
    </xsl:call-template>
  </xsl:template>

  <xsl:template name="footer.navigation">
    <xsl:param name="prev" select="/.." />
    <xsl:param name="next" select="/.." />
    <xsl:param name="nav.context" />

    <xsl:variable name="home" select="/*[1]" />
    <xsl:variable name="up" select="parent::*" />
    <xsl:call-template name="my.navigation">
      <xsl:with-param name="prev" select="$prev" />
      <xsl:with-param name="next" select="$next" />
      <xsl:with-param name="nav.context" select="$nav.context" />
    </xsl:call-template>
  </xsl:template>

  <!-- Originally from /usr/share/sgml/docbook/xsl-ns-stylesheets-1.78.1/xhtml/chunk-common.xsl ; heavily modified -->
  <xsl:template name="my.navigation">
    <xsl:param name="prev" select="/.." />
    <xsl:param name="next" select="/.." />
    <xsl:param name="nav.context" />

    <xsl:variable name="up" select="parent::*" />

    <nav class="navheader">
      <div class="nav-title">
        <xsl:apply-templates select="$up" mode="object.title.markup" />
      </div>
      <div class="nav-links">
        <span class="nav-prev">
          <xsl:if test="$prev">
            <a accesskey="p">
              <xsl:attribute name="href">
                <xsl:call-template name="href.target">
                  <xsl:with-param name="object" select="$prev" />
                </xsl:call-template>
              </xsl:attribute>
              <xsl:call-template name="navig.content">
                <xsl:with-param name="direction" select="'prev'" />
              </xsl:call-template>
              <xsl:value-of select="$xref.label-title.separator" />
              <xsl:apply-templates select="$prev" mode="object.xref.markup" />
            </a>
          </xsl:if>
        </span>
        <xsl:text> </xsl:text>
        <span class="nav-next">
          <xsl:if test="$next">
            <a accesskey="n">
              <xsl:attribute name="href">
                <xsl:call-template name="href.target">
                  <xsl:with-param name="object" select="$next" />
                </xsl:call-template>
              </xsl:attribute>
              <xsl:call-template name="navig.content">
                <xsl:with-param name="direction" select="'next'" />
              </xsl:call-template>
              <xsl:value-of select="$xref.label-title.separator" />
              <xsl:apply-templates select="$next" mode="object.xref.markup" />
            </a>
          </xsl:if>
        </span>
      </div>
    </nav>
  </xsl:template>

  <!-- ==================================================================== -->

</xsl:stylesheet>
