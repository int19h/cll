<?xml version='1.0'?>

<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
  xmlns:fo="http://www.w3.org/1999/XSL/Format"
  xmlns:docbook="http://docbook.org/ns/docbook"
  xmlns="http://www.w3.org/1999/xhtml"
  exclude-result-prefixes="fo docbook"
  version="1.0">

  <xsl:import href="docbook2html_config_common.xsl"/>
  <xsl:import href="docbook2html_config_xhtml.xsl"/>
  <xsl:param name="reading.bar" select="true()"/>

  <!-- Keep the XHTML5 chunk wrapper's head and attributes. It supplies the
       rendered chunk and the neighbours from the same DocBook traversal. -->
  <xsl:template name="chunk-element-content">
    <xsl:param name="prev" select="/.."/>
    <xsl:param name="next" select="/.."/>
    <xsl:param name="content"><xsl:apply-imports/></xsl:param>
    <xsl:call-template name="user.preroot"/>
    <html>
      <xsl:call-template name="root.attributes"/>
      <xsl:call-template name="html.head">
        <xsl:with-param name="prev" select="$prev"/>
        <xsl:with-param name="next" select="$next"/>
      </xsl:call-template>
      <body>
        <xsl:call-template name="body.attributes"/>
        <xsl:call-template name="reading-body">
          <xsl:with-param name="prev" select="$prev"/>
          <xsl:with-param name="next" select="$next"/>
          <xsl:with-param name="content" select="$content"/>
        </xsl:call-template>
      </body>
    </html>
    <xsl:value-of select="$chunk.append"/>
  </xsl:template>
  <!-- We only actually have 2 levels, but if we're going to chunk, let's chunk. -->
  <xsl:param name="chunk.section.depth" select="8"></xsl:param>

</xsl:stylesheet>
