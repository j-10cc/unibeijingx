#!/usr/bin/env python3
"""Render the maintained Markdown guide and screenshots into one user PDF."""
import argparse
import html
from pathlib import Path
import re
from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Image, Table, TableStyle, KeepTogether

ROOT=Path(__file__).resolve().parents[3]

def render(source, output, font):
    pdfmetrics.registerFont(TTFont('Guide',str(font)))
    pdfmetrics.registerFontFamily('Guide',normal='Guide',bold='Guide',italic='Guide',boldItalic='Guide')
    style=ParagraphStyle('body',fontName='Guide',fontSize=10,leading=16,spaceAfter=7,wordWrap='CJK',textColor=colors.HexColor('#202b36'))
    headings={1:ParagraphStyle('title',parent=style,fontSize=22,leading=30,spaceAfter=16),2:ParagraphStyle('section',parent=style,fontSize=15,leading=23,spaceBefore=14,spaceAfter=9,keepWithNext=True),3:ParagraphStyle('subsection',parent=style,fontSize=11.5,leading=18,spaceBefore=8,keepWithNext=True)}
    small=ParagraphStyle('caption',parent=style,fontSize=8.5,leading=13,textColor=colors.HexColor('#596674'),alignment=TA_CENTER)
    cell=ParagraphStyle('cell',parent=style,fontSize=9,leading=14,spaceAfter=0)
    def markup(s):
        s=html.escape(s)
        s=re.sub(r'\[([^\]]+)\]\(([^)]+)\)',lambda m:'<link href="'+m[2]+'" color="#245679">'+m[1]+'</link>',s)
        s=re.sub(r'`([^`]+)`',r'<font color="#245679">\1</font>',s)
        s=re.sub(r'\*\*([^*]+)\*\*',r'<b>\1</b>',s)
        s=re.sub(r'\*([^*]+)\*',r'<i>\1</i>',s)
        return s
    def image(s,maxw=320,maxh=250):
        match=re.search(r'!\[([^\]]*)\]\(([^)]+)\)',s);assert match,s
        p=source.parent/match[2];w,h=ImageReader(str(p)).getSize();scale=min(maxw/w,maxh/h,1.6)
        return Image(str(p),w*scale,h*scale)
    story=[];lines=source.read_text().splitlines();i=0
    while i<len(lines):
        line=lines[i].strip();i+=1
        if not line:continue
        if line.startswith('|'):
            rows=[line]
            while i<len(lines) and lines[i].strip().startswith('|'):rows.append(lines[i].strip());i+=1
            values=[[x.strip() for x in row.strip('|').split('|')] for row in rows if not re.fullmatch(r'[| :\-]+',row)]
            widths=[164,164,164] if len(values[0])==3 else [246,246]
            cells=[]
            for row in values:
                cells.append([image(v,widths[j]-16,230) if '![' in v else Paragraph(markup(v),cell) for j,v in enumerate(row)])
            table=Table(cells,colWidths=widths,repeatRows=1,hAlign='LEFT')
            table.setStyle(TableStyle([('VALIGN',(0,0),(-1,-1),'TOP'),('BACKGROUND',(0,0),(-1,0),colors.HexColor('#eaf0f4')),('LINEBELOW',(0,0),(-1,0),0.7,colors.HexColor('#a7b6c2')),('LINEBELOW',(0,1),(-1,-1),0.3,colors.HexColor('#dce2e7')),('LEFTPADDING',(0,0),(-1,-1),7),('RIGHTPADDING',(0,0),(-1,-1),7),('TOPPADDING',(0,0),(-1,-1),8),('BOTTOMPADDING',(0,0),(-1,-1),8)]))
            story.extend([table,Spacer(1,10)]);continue
        if line.startswith('!['):
            block=[image(line),Spacer(1,5)]
            if i+1<len(lines) and not lines[i].strip() and lines[i+1].startswith('*'):
                block.append(Paragraph(markup(lines[i+1].strip()),small));i+=2
            story.append(KeepTogether(block));continue
        match=re.match(r'^(#{1,3}) (.*)',line)
        if match:story.append(Paragraph(markup(match[2]),headings[len(match[1])]))
        elif re.match(r'^(\d+\. |[-] )',line):
            marker,body=re.match(r'^(\d+\.|-) (.*)',line).groups()
            story.append(Paragraph(markup(marker+' '+body),style))
        else:
            while i<len(lines) and lines[i].strip() and not re.match(r'^(#|\||!\[|\d+\. |[-] )',lines[i]):line+=' '+lines[i].strip();i+=1
            story.append(Paragraph(markup(line),style))
    output.parent.mkdir(parents=True,exist_ok=True)
    def page(canvas,doc):
        canvas.setFont('Guide',8);canvas.setFillColor(colors.HexColor('#667581'))
        if doc.page>1:canvas.drawString(51,812,'UniBeijingX · 使用手册')
        canvas.drawRightString(543,29,str(doc.page))
    doc=SimpleDocTemplate(str(output),pagesize=(595.28,841.89),rightMargin=52,leftMargin=51,topMargin=49,bottomMargin=48,title=source.read_text().splitlines()[0].lstrip('# '),author='j10cc',pageCompression=1)
    doc.build(story,onFirstPage=page,onLaterPages=page)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--source',type=Path,default=ROOT/'docs/USER_GUIDE_zh-CN.md');p.add_argument('--output',type=Path,default=ROOT/'.build/current/manual/UniBeijingX-用户手册.pdf');p.add_argument('--font',type=Path,default=Path('/Library/Fonts/Arial Unicode.ttf'));a=p.parse_args();render(a.source,a.output,a.font)
