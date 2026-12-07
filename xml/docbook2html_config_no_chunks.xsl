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

  <xsl:template match="*" mode="process.root">
    <xsl:choose>
      <xsl:when test="$show.revisionflag != 0"><xsl:apply-imports/></xsl:when>
      <xsl:otherwise>
        <xsl:call-template name="user.preroot"/>
        <xsl:call-template name="root.messages"/>
        <html>
          <xsl:call-template name="root.attributes"/>
          <head>
            <xsl:call-template name="system.head.content"/>
            <xsl:call-template name="head.content"/>
            <xsl:call-template name="user.head.content"/>
          </head>
          <body>
            <xsl:call-template name="body.attributes"/>
            <xsl:call-template name="reading-body">
              <xsl:with-param name="content"><xsl:apply-templates select="."/></xsl:with-param>
              <xsl:with-param name="single" select="true()"/>
            </xsl:call-template>
          </body>
        </html>
        <xsl:value-of select="$html.append"/>
        <xsl:call-template name="generate.css.files"/>
      </xsl:otherwise>
    </xsl:choose>
  </xsl:template>

  <!-- Add in the back to book info link -->
  <xsl:template name="user.header.content">
    <xsl:call-template name="back-to-info-link"/>
    <hr/>
  </xsl:template>
  
  <xsl:template name="user.footer.content">
    <hr/>
    <xsl:call-template name="back-to-info-link"/>
  </xsl:template>
</xsl:stylesheet>
