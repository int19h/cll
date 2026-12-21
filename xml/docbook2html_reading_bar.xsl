<?xml version="1.0"?>
<xsl:stylesheet version="1.0"
  xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
  xmlns="http://www.w3.org/1999/xhtml"
  xmlns:h="http://www.w3.org/1999/xhtml"
  xmlns:exsl="http://exslt.org/common"
  exclude-result-prefixes="h exsl">

  <!-- The repository that hosts the book source. The HTML build setting
       book_source_url (or CLL_BOOK_SOURCE_URL) overrides it, so a fork's
       online book links to its own repository (issue #576). The default
       names this edition's repository. -->
  <xsl:param name="book.source.url" select="'https://github.com/int19h/cll'"/>

  <xsl:template name="reading-body">
    <xsl:param name="content"/>
    <xsl:param name="prev" select="/.."/>
    <xsl:param name="next" select="/.."/>
    <xsl:param name="single" select="false()"/>
    <xsl:variable name="chapter" select="ancestor-or-self::*[self::chapter or self::appendix or self::preface][1]"/>
    <a id="reading-skip" class="reading-skip" href="#text" aria-label="Skip to text"/>
    <header id="reading-bar" class="reading-bar">
      <nav class="reading-nav" aria-label="Book">
        <button type="button" class="reading-icon reading-toc-toggle" popovertarget="reading-contents" title="Table of contents" aria-label="Table of contents">
          <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'toc'"/></xsl:call-template>
        </button>
        <div class="reading-middle">
          <xsl:if test="not($single)">
            <xsl:call-template name="reading-neighbour"><xsl:with-param name="target" select="$prev"/><xsl:with-param name="previous" select="true()"/></xsl:call-template>
          </xsl:if>
          <div class="reading-title">
            <span class="reading-quiet">Current page: </span>
            <xsl:call-template name="reading-visible-title"/>
          </div>
          <xsl:if test="not($single)">
            <xsl:call-template name="reading-neighbour"><xsl:with-param name="target" select="$next"/></xsl:call-template>
          </xsl:if>
        </div>
        <div class="reading-right">
          <xsl:call-template name="reading-about-links"><xsl:with-param name="icons-only" select="true()"/></xsl:call-template>
          <div class="reading-settings reading-wide" hidden="hidden">
            <button type="button" class="reading-icon reading-width-toggle" popovertarget="reading-width" title="Text width" aria-label="Text width">
              <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'width'"/></xsl:call-template>
            </button>
            <button type="button" class="reading-icon reading-theme-toggle" popovertarget="reading-theme" title="Colour theme" aria-label="Colour theme">
              <span data-theme-icon="automatic"><xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'automatic'"/></xsl:call-template></span>
              <span data-theme-icon="light" hidden="hidden"><xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'light'"/></xsl:call-template></span>
              <span data-theme-icon="dark" hidden="hidden"><xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'dark'"/></xsl:call-template></span>
            </button>
          </div>
          <button type="button" class="reading-icon reading-more-toggle" popovertarget="reading-more" title="More" aria-label="More">
            <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'more'"/></xsl:call-template>
          </button>
        </div>
      </nav>
    </header>
    <main id="text" tabindex="-1">
      <xsl:if test="self::section and $chapter">
        <h1 class="reading-running-head">
          <a>
            <xsl:attribute name="href"><xsl:call-template name="href.target"><xsl:with-param name="object" select="$chapter"/></xsl:call-template></xsl:attribute>
            <xsl:call-template name="reading-visible-title"><xsl:with-param name="object" select="$chapter"/></xsl:call-template>
          </a>
        </h1>
      </xsl:if>
      <xsl:choose>
        <xsl:when test="self::book">
          <xsl:apply-templates select="exsl:node-set($content)/node()" mode="reading-title-page"/>
        </xsl:when>
        <xsl:when test="self::section and parent::section">
          <xsl:apply-templates select="exsl:node-set($content)/node()" mode="reading-section-headings">
            <xsl:with-param name="offset" select="count(ancestor::section)"/>
          </xsl:apply-templates>
        </xsl:when>
        <xsl:otherwise><xsl:copy-of select="$content"/></xsl:otherwise>
      </xsl:choose>
    </main>
    <xsl:if test="$prev or $next">
      <nav id="reading-end" aria-label="Previous and next">
        <hr/>
        <div class="reading-end-links">
          <xsl:if test="$prev">
            <xsl:call-template name="reading-neighbour"><xsl:with-param name="target" select="$prev"/><xsl:with-param name="previous" select="true()"/><xsl:with-param name="end" select="true()"/></xsl:call-template>
          </xsl:if>
          <xsl:if test="$next">
            <xsl:call-template name="reading-neighbour"><xsl:with-param name="target" select="$next"/><xsl:with-param name="end" select="true()"/></xsl:call-template>
          </xsl:if>
        </div>
      </nav>
    </xsl:if>
    <xsl:if test="not($single)"><script src="./assets/scripts/sance.js"></script></xsl:if>
    <xsl:call-template name="reading-contents">
      <xsl:with-param name="single" select="$single"/>
      <xsl:with-param name="chapter" select="$chapter"/>
    </xsl:call-template>
    <section id="reading-theme" class="reading-popover reading-menu reading-theme-menu" popover="auto" role="group" aria-label="Colour theme">
      <xsl:call-template name="reading-theme-choices"/>
    </section>
    <section id="reading-width" class="reading-popover reading-menu reading-width-menu" popover="auto" role="group" aria-labelledby="reading-width-label">
      <div class="reading-width-head">
        <label id="reading-width-label" for="reading-width-range">Text width</label>
        <output id="reading-width-value" for="reading-width-range">100%</output>
        <button type="button" class="reading-width-reset" aria-label="Reset text width" disabled="disabled">Reset</button>
      </div>
      <div class="reading-width-row">
        <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'page-narrow'"/></xsl:call-template>
        <input type="range" id="reading-width-range" min="30" max="57" step="1" value="38" aria-valuetext="100%"/>
        <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'page-wide'"/></xsl:call-template>
      </div>
    </section>
    <section id="reading-more" class="reading-popover reading-menu reading-more-menu" popover="auto" role="group" aria-label="More">
      <div class="reading-more-themes" role="group" aria-labelledby="reading-more-label" hidden="hidden">
        <div id="reading-more-label">Colour theme</div>
      </div>
      <xsl:call-template name="reading-about-links"/>
    </section>
  </xsl:template>

  <!-- Only visit the top-level book wrapper. Copy chapter content as-is. -->
  <xsl:template match="node()" mode="reading-title-page"><xsl:copy-of select="."/></xsl:template>
  <xsl:template match="h:*[@class='book']" mode="reading-title-page">
    <xsl:copy>
      <xsl:copy-of select="@*"/>
      <xsl:apply-templates select="node()" mode="reading-title-page"/>
    </xsl:copy>
  </xsl:template>
  <xsl:template match="h:div[@class='toc']" mode="reading-title-page">
    <nav id="reading-full-contents" role="doc-toc" aria-label="Table of contents"><xsl:copy-of select="."/></nav>
  </xsl:template>

  <!-- A subsection can be its own page. Its title is the first heading
       below the chapter's h1, regardless of its depth in the whole book. -->
  <xsl:template match="node()" mode="reading-section-headings">
    <xsl:param name="offset"/>
    <xsl:copy>
      <xsl:copy-of select="@*"/>
      <xsl:apply-templates select="node()" mode="reading-section-headings">
        <xsl:with-param name="offset" select="$offset"/>
      </xsl:apply-templates>
    </xsl:copy>
  </xsl:template>
  <xsl:template match="h:h3|h:h4|h:h5|h:h6" mode="reading-section-headings">
    <xsl:param name="offset"/>
    <xsl:variable name="level" select="number(substring(local-name(), 2)) - $offset"/>
    <xsl:variable name="heading">
      <xsl:choose>
        <xsl:when test="$level &lt; 2">h2</xsl:when>
        <xsl:otherwise><xsl:value-of select="concat('h', $level)"/></xsl:otherwise>
      </xsl:choose>
    </xsl:variable>
    <xsl:element name="{$heading}" namespace="http://www.w3.org/1999/xhtml">
      <xsl:copy-of select="@*|node()"/>
    </xsl:element>
  </xsl:template>

  <xsl:template name="reading-visible-title">
    <xsl:param name="object" select="."/>
    <xsl:variable name="title"><xsl:apply-templates select="$object" mode="object.title.markup"/></xsl:variable>
    <xsl:apply-templates select="exsl:node-set($title)/node()" mode="cll.index.language"/>
  </xsl:template>

  <xsl:template name="reading-neighbour">
    <xsl:param name="target"/>
    <xsl:param name="previous" select="false()"/>
    <xsl:param name="end" select="false()"/>
    <xsl:variable name="direction"><xsl:choose><xsl:when test="$previous">prev</xsl:when><xsl:otherwise>next</xsl:otherwise></xsl:choose></xsl:variable>
    <xsl:variable name="label"><xsl:choose><xsl:when test="$previous">Previous</xsl:when><xsl:otherwise>Next</xsl:otherwise></xsl:choose></xsl:variable>
    <xsl:variable name="title"><xsl:apply-templates select="$target" mode="object.title.markup"/></xsl:variable>
    <xsl:choose>
      <xsl:when test="$target">
        <a rel="{$direction}">
          <xsl:attribute name="href"><xsl:call-template name="href.target"><xsl:with-param name="object" select="$target"/></xsl:call-template></xsl:attribute>
          <xsl:choose>
            <xsl:when test="$end">
              <xsl:attribute name="class">reading-end-link</xsl:attribute>
              <span class="reading-direction"><xsl:if test="$previous">‹ </xsl:if><xsl:value-of select="$label"/><xsl:if test="not($previous)"> ›</xsl:if></span>
              <xsl:apply-templates select="exsl:node-set($title)/node()" mode="cll.index.language"/>
            </xsl:when>
            <xsl:otherwise>
              <xsl:attribute name="class">reading-icon</xsl:attribute>
              <xsl:attribute name="accesskey"><xsl:value-of select="substring($direction, 1, 1)"/></xsl:attribute>
              <xsl:attribute name="title"><xsl:value-of select="concat($label, ': ', normalize-space($title))"/></xsl:attribute>
              <xsl:attribute name="aria-label"><xsl:value-of select="concat($label, ': ', normalize-space($title))"/></xsl:attribute>
              <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="$direction"/></xsl:call-template>
            </xsl:otherwise>
          </xsl:choose>
        </a>
      </xsl:when>
      <xsl:otherwise>
        <span class="reading-icon reading-unavailable" aria-hidden="true">
          <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="$direction"/></xsl:call-template>
        </span>
      </xsl:otherwise>
    </xsl:choose>
  </xsl:template>

  <xsl:template name="reading-about-links">
    <xsl:param name="icons-only" select="false()"/>
    <xsl:variable name="link-class"><xsl:choose><xsl:when test="$icons-only">reading-icon reading-wide</xsl:when><xsl:otherwise>reading-menu-link</xsl:otherwise></xsl:choose></xsl:variable>
    <a href="{$book.info.url}" title="About this book (Lojban wiki)" class="{$link-class}">
      <xsl:if test="$icons-only"><xsl:attribute name="aria-label">About this book</xsl:attribute></xsl:if>
      <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'info'"/></xsl:call-template>
      <xsl:if test="not($icons-only)"><span>About this book</span></xsl:if>
    </a>
    <a href="{$book.source.url}" title="Source on GitHub" class="{$link-class}">
      <xsl:choose>
        <xsl:when test="$icons-only">
          <xsl:attribute name="aria-label">Source on GitHub</xsl:attribute>
          <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'github'"/></xsl:call-template>
        </xsl:when>
        <xsl:otherwise>
          <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'github-reference'"/></xsl:call-template>
          <span>Source on GitHub</span>
        </xsl:otherwise>
      </xsl:choose>
    </a>
  </xsl:template>

  <xsl:template name="reading-theme-choices">
    <xsl:call-template name="reading-choice"><xsl:with-param name="choice" select="'automatic'"/><xsl:with-param name="label" select="'Automatic'"/></xsl:call-template>
    <xsl:call-template name="reading-choice"><xsl:with-param name="choice" select="'light'"/><xsl:with-param name="label" select="'Light'"/></xsl:call-template>
    <xsl:call-template name="reading-choice"><xsl:with-param name="choice" select="'dark'"/><xsl:with-param name="label" select="'Dark'"/></xsl:call-template>
  </xsl:template>

  <xsl:template name="reading-choice">
    <xsl:param name="choice"/>
    <xsl:param name="label"/>
    <button type="button" class="reading-option" data-theme-choice="{$choice}" aria-pressed="{$choice = 'automatic'}">
      <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="$choice"/></xsl:call-template>
      <span><xsl:value-of select="$label"/></span>
      <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'check'"/></xsl:call-template>
    </button>
  </xsl:template>

  <xsl:template name="reading-contents">
    <xsl:param name="single"/>
    <xsl:param name="chapter"/>
    <xsl:variable name="here" select="."/>
    <nav id="reading-contents" class="reading-popover" role="doc-toc" aria-labelledby="reading-contents-label" popover="auto">
      <xsl:if test="$single"><xsl:attribute name="data-follow">location</xsl:attribute></xsl:if>
      <div class="reading-contents-layout">
        <div class="reading-popover-head">
          <span id="reading-contents-label">Contents</span>
          <button type="button" class="reading-icon" popovertarget="reading-contents" popovertargetaction="hide" title="Close contents" aria-label="Close contents">
            <xsl:call-template name="reading-icon"><xsl:with-param name="name" select="'close'"/></xsl:call-template>
          </button>
        </div>
        <ol>
          <li>
            <xsl:for-each select="/*">
              <xsl:call-template name="reading-contents-link">
                <xsl:with-param name="here" select="$here[not($single)]"/>
                <xsl:with-param name="label"><xsl:choose><xsl:when test="$single">Title page</xsl:when><xsl:otherwise>Title page and full contents</xsl:otherwise></xsl:choose></xsl:with-param>
              </xsl:call-template>
            </xsl:for-each>
          </li>
          <xsl:for-each select="/*/*[self::chapter or self::appendix or self::preface]">
            <li>
              <xsl:choose>
                <xsl:when test="section and ($single or generate-id(.) = generate-id($chapter))">
                  <details>
                    <xsl:if test="not($single)"><xsl:attribute name="open">open</xsl:attribute></xsl:if>
                    <summary class="reading-chapter-toggle">
                      <xsl:if test="not($single) and generate-id(.) = generate-id($here)"><xsl:attribute name="aria-current">page</xsl:attribute></xsl:if>
                      <xsl:call-template name="reading-contents-label"/>
                    </summary>
                    <ol>
                      <xsl:if test="$single">
                        <li><xsl:call-template name="reading-contents-link"><xsl:with-param name="label" select="'Start of chapter'"/></xsl:call-template></li>
                      </xsl:if>
                      <xsl:for-each select=".//section">
                        <li>
                          <xsl:call-template name="reading-contents-link"><xsl:with-param name="here" select="$here[not($single)]"/></xsl:call-template>
                        </li>
                      </xsl:for-each>
                    </ol>
                  </details>
                </xsl:when>
                <xsl:otherwise>
                  <xsl:call-template name="reading-contents-link"><xsl:with-param name="here" select="$here[not($single)]"/></xsl:call-template>
                </xsl:otherwise>
              </xsl:choose>
            </li>
          </xsl:for-each>
          <xsl:for-each select="/*/*[self::glossary or self::index]">
            <li>
              <xsl:if test="position() = 1"><xsl:attribute name="class">reading-contents-back</xsl:attribute></xsl:if>
              <xsl:call-template name="reading-contents-link"><xsl:with-param name="here" select="$here[not($single)]"/></xsl:call-template>
            </li>
          </xsl:for-each>
        </ol>
      </div>
    </nav>
  </xsl:template>

  <xsl:template name="reading-contents-link">
    <xsl:param name="here" select="/.."/>
    <xsl:param name="label"/>
    <a class="reading-entry">
      <xsl:attribute name="href"><xsl:call-template name="href.target"/></xsl:attribute>
      <xsl:if test="generate-id(.) = generate-id($here)"><xsl:attribute name="aria-current">page</xsl:attribute></xsl:if>
      <xsl:call-template name="reading-contents-label"><xsl:with-param name="label" select="$label"/></xsl:call-template>
    </a>
  </xsl:template>

  <xsl:template name="reading-contents-label">
    <xsl:param name="label"/>
    <span>
      <xsl:if test="not($label)">
        <xsl:variable name="number"><xsl:apply-templates select="." mode="label.markup"/></xsl:variable>
        <xsl:if test="string($number) != ''"><xsl:value-of select="$number"/><xsl:text>. </xsl:text></xsl:if>
      </xsl:if>
    </span>
    <xsl:text> </xsl:text>
    <xsl:choose>
      <xsl:when test="$label"><xsl:value-of select="$label"/></xsl:when>
      <xsl:otherwise>
        <xsl:variable name="title"><xsl:apply-templates select="." mode="title.markup"/></xsl:variable>
        <!-- Keep the whole title in one grid cell. The direct span is
             reserved for the section number. -->
        <bdi><xsl:apply-templates select="exsl:node-set($title)/node()" mode="cll.index.language"/></bdi>
      </xsl:otherwise>
    </xsl:choose>
  </xsl:template>

  <xsl:template name="reading-icon">
    <xsl:param name="name"/>
    <xsl:copy-of select="exsl:node-set($reading.icons)/*[@name = $name]/*"/>
  </xsl:template>

  <xsl:variable name="reading.icons">
    <icon xmlns="" name="toc"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><circle class="fill" cx="3.6" cy="5" r="1.15"/><circle class="fill" cx="3.6" cy="10" r="1.15"/><circle class="fill" cx="3.6" cy="15" r="1.15"/><path d="M7.5 5h10M7.5 10h10M7.5 15h10"/></svg></icon>
    <icon xmlns="" name="prev"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><path d="M12.5 4.5 7 10l5.5 5.5"/></svg></icon>
    <icon xmlns="" name="next"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><path d="M7.5 4.5 13 10l-5.5 5.5"/></svg></icon>
    <icon xmlns="" name="automatic"><svg xmlns="http://www.w3.org/2000/svg" class="i-auto" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="6.5"/><path class="fill" d="M10 3.5a6.5 6.5 0 0 1 0 13z"/></svg></icon>
    <icon xmlns="" name="light"><svg xmlns="http://www.w3.org/2000/svg" class="i-light" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="3.4"/><path d="M10 1.8v2.1M10 16.1v2.1M1.8 10h2.1M16.1 10h2.1M4.2 4.2l1.5 1.5M14.3 14.3l1.5 1.5M4.2 15.8l1.5-1.5M14.3 5.7l1.5-1.5"/></svg></icon>
    <icon xmlns="" name="dark"><svg xmlns="http://www.w3.org/2000/svg" class="i-dark" viewBox="0 0 20 20" aria-hidden="true"><path d="M15.8 12.4A6.6 6.6 0 0 1 7.6 4.2a6.6 6.6 0 1 0 8.2 8.2z"/></svg></icon>
    <icon xmlns="" name="info"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="7.3"/><path d="M10 9v5"/><circle class="fill" cx="10" cy="6.3" r="0.95"/></svg></icon>
    <icon xmlns="" name="github"><svg xmlns="http://www.w3.org/2000/svg" class="i-github" viewBox="0 0 16 16" aria-hidden="true"><path id="reading-github-mark" class="fill" d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8z"/></svg></icon>
    <icon xmlns="" name="github-reference"><svg xmlns="http://www.w3.org/2000/svg" class="i-github" viewBox="0 0 16 16" aria-hidden="true"><use class="fill" href="#reading-github-mark"/></svg></icon>
    <icon xmlns="" name="width"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><path d="M2.5 4v12M17.5 4v12M5.5 10h9M8 7.5 5.5 10 8 12.5M12 7.5l2.5 2.5-2.5 2.5"/></svg></icon>
    <icon xmlns="" name="page-narrow"><svg xmlns="http://www.w3.org/2000/svg" class="i-page" viewBox="0 0 24 24" aria-hidden="true"><rect x="3.5" y="2.5" width="17" height="19" rx="2"/><path d="M9.5 8h5M9.5 12h5M9.5 16h5"/></svg></icon>
    <icon xmlns="" name="page-wide"><svg xmlns="http://www.w3.org/2000/svg" class="i-page" viewBox="0 0 24 24" aria-hidden="true"><rect x="3.5" y="2.5" width="17" height="19" rx="2"/><path d="M6.5 8h11M6.5 12h11M6.5 16h11"/></svg></icon>
    <icon xmlns="" name="more"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><circle class="fill" cx="4.5" cy="10" r="1.5"/><circle class="fill" cx="10" cy="10" r="1.5"/><circle class="fill" cx="15.5" cy="10" r="1.5"/></svg></icon>
    <icon xmlns="" name="close"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" aria-hidden="true"><path d="M5.5 5.5l9 9M14.5 5.5l-9 9"/></svg></icon>
    <icon xmlns="" name="check"><svg xmlns="http://www.w3.org/2000/svg" data-icon="check" class="check" viewBox="0 0 20 20" aria-hidden="true"><path d="M4.5 10.5 8 14l7.5-8"/></svg></icon>
  </xsl:variable>
</xsl:stylesheet>
