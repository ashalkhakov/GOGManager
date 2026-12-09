#!/usr/bin/env python3
# GOGManager's XIBs (AppKit/*.xib), written out: the windows, the sheets,
# the menus, as the HIG (OS X, 2014) has them. The XIBs are what the apps
# load and what Interface Builder opens; this writes them alike (frames,
# outlets, the toolbar, the context menus) after a change to one:
#
#   python3 Scripts/xibgen.py AppKit
#
# Tests/hig-check.py then checks them (make check).
#
# This is free and unencumbered software released into the public domain.
import os
import sys
from xml.sax.saxutils import escape

OUT = sys.argv[1]


def esc(s):
    return escape(s, {'"': '&quot;'})


HEAD = '''<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.Cocoa.XIB" version="3.0" toolsVersion="24127" targetRuntime="MacOSX.Cocoa" propertyAccessControl="none" customObjectInstantitationMethod="direct">
  <dependencies>
    <deployment identifier="macosx"/>
    <plugIn identifier="com.apple.InterfaceBuilder.CocoaPlugin" version="24127"/>
  </dependencies>
  <objects>
'''
TAIL = '''  </objects>
</document>
'''

ESCAPE_KEY = '<string key="keyEquivalent" base64-UTF8="YES">\nGw\n</string>'  # Escape, as Interface Builder writes it


def mask(m):
    if not m:
        return '<autoresizingMask key="autoresizingMask" flexibleMaxX="YES" flexibleMinY="YES"/>'
    return '<autoresizingMask key="autoresizingMask" %s/>' % ' '.join('%s="YES"' % k for k in m.split())


def frame(x, y, w, h):
    return '<rect key="frame" x="%s" y="%s" width="%s" height="%s"/>' % (x, y, w, h)


def font(kind='system'):
    return '<font key="font" metaFont="%s"/>' % kind


TC = '<color key="textColor" name="labelColor" catalog="System" colorSpace="catalog"/>'
STC = '<color key="textColor" name="secondaryLabelColor" catalog="System" colorSpace="catalog"/>'
CTC = '<color key="textColor" name="controlTextColor" catalog="System" colorSpace="catalog"/>'
BG = '<color key="backgroundColor" name="textBackgroundColor" catalog="System" colorSpace="catalog"/>'
CBG = '<color key="backgroundColor" name="controlColor" catalog="System" colorSpace="catalog"/>'


def label(id, x, y, w, h, text, m='', align=None, wrap=False, small=False, bold=False, secondary=False, selectable=True):
    a = ' alignment="%s"' % align if align else ''
    lb = 'wordWrapping' if wrap else 'truncatingTail'
    f = font('systemBold' if bold else 'smallSystem' if small else 'system')
    sel = ' selectable="YES"' if selectable else ''
    return f'''<textField horizontalHuggingPriority="251" verticalHuggingPriority="750" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <textFieldCell key="cell" lineBreakMode="{lb}"{sel}{a} title="{esc(text)}" id="{id}Cell">
    {f}
    {STC if secondary else TC}
    {BG}
  </textFieldCell>
</textField>'''


def field(id, x, y, w, h, m='', placeholder='', action=None):
    ph = ' placeholderString="%s"' % esc(placeholder) if placeholder else ''
    conn = f'<connections><action selector="{action}" target="-2" id="{id}Action"/></connections>' if action else ''
    return f'''<textField verticalHuggingPriority="750" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <textFieldCell key="cell" scrollable="YES" lineBreakMode="clipping" selectable="YES" editable="YES" sendsActionOnEndEditing="YES" borderStyle="bezel"{ph} drawsBackground="YES" id="{id}Cell">
    {font()}
    {CTC}
    {BG}
  </textFieldCell>
  {conn}
</textField>'''


def button(id, x, y, w, h, title, action, m='', target='-2', key=None, escape_key=False, small=False, bezel='rounded'):
    ke = f' keyEquivalent="{key}"' if key else ''
    cs = ' controlSize="small"' if small else ''
    esc_key = ESCAPE_KEY if escape_key else ''
    return f'''<button verticalHuggingPriority="750" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <buttonCell key="cell" type="push" title="{esc(title)}" bezelStyle="{bezel}" alignment="center"{cs} borderStyle="border" imageScaling="proportionallyDown" inset="2"{ke} id="{id}Cell">
    <behavior key="behavior" pushIn="YES" lightByBackground="YES" lightByGray="YES"/>
    {font('smallSystem' if small else 'system')}
    {esc_key}
  </buttonCell>
  <connections><action selector="{action}" target="{target}" id="{id}Action"/></connections>
</button>'''


def check(id, x, y, w, h, title, action, m=''):
    return f'''<button identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <buttonCell key="cell" type="check" title="{esc(title)}" bezelStyle="regularSquare" imagePosition="left" inset="2" id="{id}Cell">
    <behavior key="behavior" changeContents="YES" doesNotDimImage="YES" lightByContents="YES"/>
    {font()}
  </buttonCell>
  <connections><action selector="{action}" target="-2" id="{id}Action"/></connections>
</button>'''


def popup(id, x, y, w, h, items, action, m=''):
    # items: (title, tag)
    on = ' state="on"'
    its = '\n'.join(f'<menuItem title="{esc(t)}"{on if i == 0 else ""} tag="{tag}" id="{id}Item{i}"/>' for i, (t, tag) in enumerate(items))
    return f'''<popUpButton verticalHuggingPriority="750" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <popUpButtonCell key="cell" type="push" title="{esc(items[0][0])}" bezelStyle="rounded" alignment="left" lineBreakMode="truncatingTail" state="on" borderStyle="borderAndBezel" tag="{items[0][1]}" imageScaling="proportionallyDown" inset="2" selectedItem="{id}Item0" id="{id}Cell">
    <behavior key="behavior" lightByBackground="YES" lightByGray="YES"/>
    {font()}
    <menu key="menu" id="{id}Menu">
      <items>
{its}
      </items>
    </menu>
  </popUpButtonCell>
  <connections><action selector="{action}" target="-2" id="{id}Action"/></connections>
</popUpButton>'''


def separator(id, x, y, w, m='widthSizable flexibleMinY'):
    return f'''<box verticalHuggingPriority="750" boxType="separator" identifier="{id}" id="{id}">
  {frame(x, y, w, 5)}
  {mask(m)}
</box>'''


def search(id, x, y, w, h, action, m=''):
    return f'''<searchField wantsLayer="YES" verticalHuggingPriority="750" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <searchFieldCell key="cell" scrollable="YES" lineBreakMode="clipping" selectable="YES" editable="YES" borderStyle="bezel" placeholderString="Search" usesSingleLineMode="YES" bezelStyle="round" sendsSearchStringImmediately="YES" id="{id}Cell">
    {font()}
    {CTC}
    {BG}
  </searchFieldCell>
  <connections><action selector="{action}" target="-2" id="{id}Action"/></connections>
</searchField>'''


def progress(id, x, y, w, h, m=''):
    return f'''<progressIndicator wantsLayer="YES" horizontalHuggingPriority="750" verticalHuggingPriority="750" maxValue="100" displayedWhenStopped="NO" bezeled="NO" indeterminate="YES" controlSize="small" style="spinning" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
</progressIndicator>'''


def bar(id, x, y, w, h, m=''):
    return f'''<progressIndicator wantsLayer="YES" verticalHuggingPriority="750" maxValue="100" bezeled="NO" style="bar" identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
</progressIndicator>'''


def table(id, x, y, w, h, columns, m='', outline=False, multiple=True, menu=None, header=True, source_list=False, empty=True,
          resizing='lastColumnOnly', hscroll=True, row_height=None, cell_classes=None):
    # columns: (identifier, title, width[, alignment]); cell_classes: a
    # column's data cell's class, by identifier, when it draws more than text
    kind = 'outlineView' if outline else 'tableView'
    cols = []
    for c in columns:
        cid, title, cw = c[:3]
        align = c[3] if len(c) > 3 else 'left'
        cls = (cell_classes or {}).get(cid)
        custom = f' customClass="{cls}"' if cls and cls != 'check' else ''
        data = f'''<buttonCell key="dataCell" type="check" bezelStyle="regularSquare" imagePosition="only" alignment="center" inset="2" id="{id}{cid}Cell">
    <behavior key="behavior" changeContents="YES" doesNotDimImage="YES" lightByContents="YES"/>
    {font()}
  </buttonCell>''' if cls == 'check' else f'''<textFieldCell key="dataCell" lineBreakMode="truncatingTail" selectable="YES" editable="NO" alignment="{align}" title="Text"{custom} id="{id}{cid}Cell">
    {font()}
    {CTC}
    {CBG}
  </textFieldCell>'''
        minw = min(30, cw)
        cols.append(f'''<tableColumn identifier="{cid}" width="{cw}" minWidth="{minw}" maxWidth="2000" id="{id}{cid}Column">
  <tableHeaderCell key="headerCell" lineBreakMode="truncatingTail" borderStyle="border" alignment="{align}" title="{esc(title)}">
    {font()}
    <color key="textColor" name="headerTextColor" catalog="System" colorSpace="catalog"/>
    <color key="backgroundColor" name="headerColor" catalog="System" colorSpace="catalog"/>
  </tableHeaderCell>
  {data}
  <tableColumnResizingMask key="resizingMask" resizeWithTable="YES" userResizable="YES"/>
</tableColumn>''')
    attrs = ''
    if outline:
        attrs += ' indentationPerLevel="14" outlineTableColumn="%s%sColumn"' % (id, columns[0][0])
    if multiple:
        attrs += ' allowsMultipleSelection="YES"'
    if not empty:
        attrs += ' allowsEmptySelection="NO"'
    if header:
        attrs += f' headerView="{id}Header"'
    if source_list:
        attrs += ' selectionHighlightStyle="sourceList" rowHeight="20"'
    else:
        attrs += ' alternatingRowBackgroundColors="YES"'
    if row_height:
        attrs += f' rowHeight="{row_height}"'
    menu_outlet = f'\n          <outlet property="menu" destination="{menu}" id="{id}MenuOutlet"/>' if menu else ''
    inner_h = h - 25 if header else h - 2
    head = f'''
  <tableHeaderView key="headerView" wantsLayer="YES" id="{id}Header">
    <rect key="frame" x="0.0" y="0.0" width="{w - 2}" height="23"/>
    <autoresizingMask key="autoresizingMask"/>
  </tableHeaderView>''' if header else ''
    hs = '' if hscroll else ' hasHorizontalScroller="NO"'
    return f'''<scrollView autohidesScrollers="YES"{hs} horizontalLineScroll="19" horizontalPageScroll="10" verticalLineScroll="19" verticalPageScroll="10" usesPredominantAxisScrolling="NO" identifier="{id}Scroll" id="{id}Scroll">
  {frame(x, y, w, h)}
  {mask(m or 'widthSizable heightSizable')}
  <clipView key="contentView" id="{id}Clip">
    <rect key="frame" x="1" y="1" width="{w - 2}" height="{h - 2}"/>
    <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
    <subviews>
      <{kind} verticalHuggingPriority="750" allowsExpansionToolTips="YES" columnAutoresizingStyle="{resizing}" columnSelection="NO"{attrs} autosaveColumns="NO" identifier="{id}" id="{id}">
        <rect key="frame" x="0.0" y="0.0" width="{w - 2}" height="{inner_h}"/>
        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
        <size key="intercellSpacing" width="3" height="2"/>
        <color key="backgroundColor" name="controlBackgroundColor" catalog="System" colorSpace="catalog"/>
        <color key="gridColor" name="gridColor" catalog="System" colorSpace="catalog"/>
        <tableColumns>
{chr(10).join(cols)}
        </tableColumns>
        <connections>
          <outlet property="dataSource" destination="-2" id="{id}DataSource"/>
          <outlet property="delegate" destination="-2" id="{id}Delegate"/>{menu_outlet}
        </connections>
      </{kind}>
    </subviews>
  </clipView>
  <scroller key="horizontalScroller" hidden="YES" wantsLayer="YES" verticalHuggingPriority="750" horizontal="YES" id="{id}HScroller">
    <rect key="frame" x="1" y="{h - 16}" width="{w - 2}" height="15"/>
    <autoresizingMask key="autoresizingMask"/>
  </scroller>
  <scroller key="verticalScroller" hidden="YES" wantsLayer="YES" verticalHuggingPriority="750" horizontal="NO" id="{id}VScroller">
    <rect key="frame" x="{w - 16}" y="{24 if header else 1}" width="15" height="{inner_h}"/>
    <autoresizingMask key="autoresizingMask"/>
  </scroller>{head}
</scrollView>'''


def textview(id, x, y, w, h, m=''):
    return f'''<scrollView borderType="none" horizontalLineScroll="10" horizontalPageScroll="10" verticalLineScroll="10" verticalPageScroll="10" hasHorizontalScroller="NO" usesPredominantAxisScrolling="NO" identifier="{id}Scroll" id="{id}Scroll">
  {frame(x, y, w, h)}
  {mask(m or 'widthSizable heightSizable')}
  <clipView key="contentView" drawsBackground="NO" id="{id}Clip">
    <rect key="frame" x="0" y="0" width="{w}" height="{h}"/>
    <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
    <subviews>
      <textView editable="NO" importsGraphics="NO" richText="NO" verticallyResizable="YES" usesFontPanel="NO" findStyle="panel" allowsUndo="NO" textCompletion="NO" spellingCorrection="NO" smartInsertDelete="NO" identifier="{id}" id="{id}">
        <rect key="frame" x="0.0" y="0.0" width="{w}" height="{h}"/>
        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
        <color key="textColor" name="textColor" catalog="System" colorSpace="catalog"/>
        <color key="backgroundColor" name="textBackgroundColor" catalog="System" colorSpace="catalog"/>
        <size key="minSize" width="{w}" height="{h}"/>
        <size key="maxSize" width="10000" height="10000000"/>
      </textView>
    </subviews>
  </clipView>
  <scroller key="horizontalScroller" hidden="YES" wantsLayer="YES" verticalHuggingPriority="750" horizontal="YES" id="{id}HScroller">
    <rect key="frame" x="-100" y="-100" width="87" height="18"/>
    <autoresizingMask key="autoresizingMask"/>
  </scroller>
  <scroller key="verticalScroller" wantsLayer="YES" verticalHuggingPriority="750" horizontal="NO" id="{id}VScroller">
    <rect key="frame" x="{w - 15}" y="0" width="15" height="{h}"/>
    <autoresizingMask key="autoresizingMask"/>
  </scroller>
</scrollView>'''


def pane(id, x, y, w, h, content, hidden=False, m='widthSizable heightSizable'):
    hid = ' hidden="YES"' if hidden else ''
    return f'''<customView{hid} identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m)}
  <subviews>
{content}
  </subviews>
</customView>'''


def split(id, x, y, w, h, vertical, children, m='', priorities=None, delegate=False):
    # children: (content, (x, y, w, h)); the panes are flipped: the first is the top or left
    subs = []
    for i, (content, (cx, cy, cw, ch)) in enumerate(children):
        subs.append(f'''<customView identifier="{id}Pane{i}" id="{id}Pane{i}">
  {frame(cx, cy, cw, ch)}
  <autoresizingMask key="autoresizingMask"/>
  <subviews>
{content}
  </subviews>
</customView>''')
    prios = ''.join('<real value="%d"/>' % p for p in (priorities or [250] * len(children)))
    v = ' vertical="YES"' if vertical else ''
    conn = f'\n  <connections><outlet property="delegate" destination="-2" id="{id}Delegate"/></connections>' if delegate else ''
    return f'''<splitView arrangesAllSubviews="NO" dividerStyle="thin"{v} identifier="{id}" id="{id}">
  {frame(x, y, w, h)}
  {mask(m or 'widthSizable heightSizable')}
  <subviews>
{chr(10).join(subs)}
  </subviews>
  <holdingPriorities>
    {prios}
  </holdingPriorities>{conn}
</splitView>'''


def toolbar_item(id, label_, view, w, h, flexible_to=None):
    for tag in ('button', 'textField', 'searchField', 'progressIndicator'):
        if view.startswith('<' + tag + ' '):
            view = view.replace('<' + tag + ' ', '<' + tag + ' key="view" ', 1)
            break
    return f'''<toolbarItem implicitItemIdentifier="{id}" label="{esc(label_)}" paletteLabel="{esc(label_)}" id="{id}">
  <nil key="toolTip"/>
  <size key="minSize" width="{w}" height="{h}"/>
  <size key="maxSize" width="{flexible_to or w}" height="{h}"/>
  {view}
</toolbarItem>'''


def toolbar(name, items, order):
    allowed = '\n'.join(items)
    default = '\n'.join(f'<toolbarItem reference="{r}"/>' for r in order)
    return f'''<toolbar key="toolbar" implicitIdentifier="{name}" autosavesConfiguration="YES" allowsUserCustomization="YES" displayMode="iconOnly" sizeMode="regular" id="toolbar">
  <allowedToolbarItems>
{allowed}
    <toolbarItem implicitItemIdentifier="NSToolbarFlexibleSpaceItem" id="toolbarFlex1"/>
    <toolbarItem implicitItemIdentifier="NSToolbarFlexibleSpaceItem" id="toolbarFlex2"/>
    <toolbarItem implicitItemIdentifier="NSToolbarSpaceItem" id="toolbarSpace"/>
  </allowedToolbarItems>
  <defaultToolbarItems>
{default}
  </defaultToolbarItems>
</toolbar>'''


def window(id, title, w, h, content, resizable=True, extra='', minsize=None, delegate=True):
    style = 'titled="YES" closable="YES" miniaturizable="YES" resizable="YES"' if resizable else 'titled="YES" closable="YES"'
    mn = f'\n  <value key="minSize" type="size" width="{minsize[0]}" height="{minsize[1]}"/>' if minsize else ''
    conn = f'\n  <connections><outlet property="delegate" destination="-2" id="{id}Delegate"/></connections>' if delegate else ''
    return f'''<window title="{esc(title)}" allowsToolTipsWhenApplicationIsInactive="NO" autorecalculatesKeyViewLoop="NO" releasedWhenClosed="NO" animationBehavior="default" identifier="{id}" id="{id}">
  <windowStyleMask key="styleMask" {style}/>
  <windowPositionMask key="initialPositionMask" leftStrut="YES" rightStrut="YES" topStrut="YES" bottomStrut="YES"/>
  <rect key="contentRect" x="200" y="200" width="{w}" height="{h}"/>
  <rect key="screenRect" x="0.0" y="0.0" width="1920" height="1175"/>{mn}
  <view key="contentView" id="{id}Content">
    <rect key="frame" x="0.0" y="0.0" width="{w}" height="{h}"/>
    <autoresizingMask key="autoresizingMask"/>
    <subviews>
{content}
    </subviews>
  </view>{extra}{conn}
  <point key="canvasLocation" x="0" y="0"/>
</window>'''


# Menus: the menu bar's and the context menus'

def item(id, title, action=None, key='', target='-1', mods=None, tag=None):
    ke = f' keyEquivalent="{key}"'
    tg = f' tag="{tag}"' if tag is not None else ''
    mm = f'\n  <modifierMask key="keyEquivalentModifierMask" {mods}/>' if mods else ''
    conn = f'\n  <connections><action selector="{action}" target="{target}" id="{id}Action"/></connections>' if action else ''
    return f'<menuItem title="{esc(title)}"{ke}{tg} id="{id}">{mm}{conn}\n</menuItem>'


def sep(id):
    return f'<menuItem isSeparatorItem="YES" id="{id}"/>'


def submenu(id, title, items, special=None, delegate=False):
    sp = f' systemMenu="{special}"' if special else ''
    its = f'\n    <items>\n{chr(10).join(items)}\n    </items>' if items else ''
    conn = f'\n    <connections><outlet property="delegate" destination="-2" id="{id}Delegate"/></connections>' if delegate else ''
    return f'''<menuItem title="{esc(title)}" id="{id}Item">
  <modifierMask key="keyEquivalentModifierMask"/>
  <menu key="submenu" title="{esc(title)}"{sp} id="{id}">{its}{conn}
  </menu>
</menuItem>'''


def context_menu(id, items):
    return f'''<menu id="{id}" userLabel="{id}">
  <items>
{chr(10).join(items)}
  </items>
  <connections><outlet property="delegate" destination="-2" id="{id}Delegate"/></connections>
</menu>'''


def document(owner_class, outlets, body):
    outs = '\n'.join(f'<outlet property="{p}" destination="{d}" id="{p}Outlet"/>' for p, d in outlets)
    return HEAD + f'''    <customObject id="-2" userLabel="File's Owner" customClass="{owner_class}">
      <connections>
{outs}
      </connections>
    </customObject>
    <customObject id="-1" userLabel="First Responder" customClass="FirstResponder"/>
    <customObject id="-3" userLabel="Application" customClass="NSObject"/>
{body}
''' + TAIL


def write(name, text):
    with open(os.path.join(OUT, name), 'w') as f:
        f.write(text)


# MainWindow.xib: a source list of the views and the server's pages, a page
# shown beside it, the toolbar (Sync, Scan Folder, what the server is
# doing, Search), and a bottom bar (the GOG account, the folder).
W, H = 1100, 660
SIDE = 200
BOTTOM = 28
PW, PH = W - SIDE - 1, H - BOTTOM

sidebar = table('sidebar', 0, 0, SIDE, PH, [('title', 'Place', 140), ('count', 'Count', 34, 'right')], outline=True, multiple=False,
                header=False, source_list=True, empty=False, resizing='firstColumnOnly', hscroll=False)

GAMES = 450
games = table('gamesTable', 0, 0, GAMES, PH - 40, [('title', 'Game', 180), ('status', 'Status', 96), ('fetch', 'To Fetch', 70, 'right'),
                                                   ('installed', 'Installed', 90)],
              menu='gamesMenu', resizing='firstColumnOnly', row_height=26,
              cell_classes={'title': 'GMIconTitleCell', 'status': 'GMCenteredCell', 'fetch': 'GMCenteredCell', 'installed': 'GMCenteredCell'})
files = table('filesOutline', 0, 0, PW - GAMES - 1, PH - 40, [('name', 'File', 200), ('category', 'Status', 96), ('os', 'System', 64),
                                                              ('language', 'Language', 76), ('size', 'Size', 70, 'right')],
              outline=True, menu='filesMenu', resizing='firstColumnOnly')
library = '\n'.join([
    split('libSplit', 0, 40, PW, PH - 40, True, [(games, (0, 0, GAMES, PH - 40)), (files, (GAMES + 1, 0, PW - GAMES - 1, PH - 40))]),
    button('downloadButton', 12, 6, 124, 32, 'Download', 'downloadSelected:', 'flexibleMaxX flexibleMaxY'),
    button('recycleButton', 12, 6, 124, 32, 'Move to Bin…', 'recycle:', 'flexibleMaxX flexibleMaxY'),
    button('ignoreButton', 138, 6, 130, 32, 'Ignore', 'ignore:', 'flexibleMaxX flexibleMaxY'),
    button('verifyButton', 270, 6, 90, 32, 'Verify', 'verify:', 'flexibleMaxX flexibleMaxY'),
    button('installButton', 362, 6, 120, 32, 'Install…', 'installOrUpgrade:', 'flexibleMaxX flexibleMaxY'),
    button('playButton', 484, 6, 80, 32, 'Play', 'play:', 'flexibleMaxX flexibleMaxY'),
    button('primaryButton', PW - 12 - 190, 6, 190, 32, 'Update All', 'primaryAction:', 'flexibleMinX flexibleMaxY'),
])
downloads = '\n'.join([
    table('queueTable', 0, 40, PW, PH - 40, [('title', 'Game', 190), ('set', 'Installer', 280), ('state', 'State', 90),
                                             ('progress', 'Progress', 200), ('why', 'Details', 120)], multiple=False, menu='queueMenu'),
    button('pauseButton', 12, 6, 100, 32, 'Pause', 'pauseItem:', 'flexibleMaxX flexibleMaxY'),
    button('retryButton', 114, 6, 90, 32, 'Retry', 'retryItem:', 'flexibleMaxX flexibleMaxY'),
    button('removeButton', 206, 6, 100, 32, 'Remove', 'removeItem:', 'flexibleMaxX flexibleMaxY'),
    button('clearButton', PW - 12 - 130 - 2 - 140, 6, 140, 32, 'Clear Finished', 'clearDone:', 'flexibleMinX flexibleMaxY'),
    button('pauseAllButton', PW - 12 - 130, 6, 130, 32, 'Pause All', 'pauseAll:', 'flexibleMinX flexibleMaxY'),
])
TOP = 220
activities = table('activitiesTable', 0, 0, PW, TOP, [('startedAt', 'Started', 170), ('kind', 'Activity', 100), ('state', 'State', 90),
                                                      ('stage', 'Progress', 400)], multiple=False)
activity = split('activitySplit', 0, 0, PW, PH, False,
                 [(activities, (0, 0, PW, TOP)), (textview('reportView', 0, 0, PW, PH - TOP - 1), (0, TOP + 1, PW, PH - TOP - 1))])
pages = '\n'.join([
    pane('libraryPage', 0, 0, PW, PH, library),
    pane('downloadsPage', 0, 0, PW, PH, downloads, hidden=True),
    pane('activityPage', 0, 0, PW, PH, activity, hidden=True),
])
content = '\n'.join([
    split('mainSplit', 0, BOTTOM, W, PH, True, [(sidebar, (0, 0, SIDE, PH)), (pages, (SIDE + 1, 0, PW, PH))], priorities=[260, 250], delegate=True),
    label('accountField', 12, 6, W - 24 - 170, 16, 'Not connected', 'widthSizable flexibleMaxY', small=True, secondary=True),
    button('gogButton', W - 12 - 160, 3, 160, 22, 'Sign In to GOG…', 'signInToGOG:', 'flexibleMinX flexibleMaxY', small=True),
])
tb = toolbar('GOGManager-Main-Toolbar', [
    toolbar_item('toolbarSync', 'Sync', button('syncButton', 0, 0, 70, 24, 'Sync', 'sync:', bezel='texturedRounded'), 70, 24),
    toolbar_item('toolbarScan', 'Scan Folder', button('scanButton', 0, 0, 100, 24, 'Scan Folder', 'scan:', bezel='texturedRounded'), 100, 24),
    toolbar_item('toolbarProgress', 'Progress', progress('progress', 0, 0, 16, 16), 16, 16),
    toolbar_item('toolbarActivity', 'Activity', label('statusField', 0, 0, 420, 17, 'Not connected', align='center', selectable=False,
                                                      secondary=True), 200, 17, 520),
    toolbar_item('toolbarSearch', 'Search', search('searchField', 0, 0, 200, 22, 'search:'), 140, 22, 260),
], ['toolbarSync', 'toolbarScan', 'toolbarFlex1', 'toolbarProgress', 'toolbarActivity', 'toolbarFlex2', 'toolbarSearch'])

menus = '\n'.join([
    context_menu('gamesMenu', [
        item('gamesPlay', 'Play', 'play:', target='-2'),
        submenu('gamesPlayProgramMenu', 'Play Program', [item('gamesPlayProgram', 'Program', 'playProgram:', target='-2')], delegate=True),
        submenu('gamesDefaultProgramMenu', 'Default Program', [item('gamesDefaultProgram', 'Program', 'makeDefaultProgram:', target='-2')],
                delegate=True),
        item('gamesShowInstall', 'Show Install Folder', 'showInstallFolder:', target='-2'),
        sep('gamesPlaySep'),
        item('gamesInstall', 'Install…', 'installGame:', target='-2'),
        item('gamesUpgrade', 'Upgrade…', 'upgradeGame:', target='-2'),
        item('gamesUninstall', 'Uninstall…', 'uninstallGame:', target='-2'),
        sep('gamesInstallSep'),
        item('gamesDownload', 'Download', 'downloadSelected:', target='-2'),
        item('gamesVerify', 'Verify Files', 'verify:', target='-2'),
        sep('gamesSep'),
        item('gamesIgnore', 'Ignore Game', 'ignore:', target='-2'),
        item('gamesRecycle', 'Move Old Installers to Bin…', 'recycle:', target='-2'),
    ]),
    context_menu('filesMenu', [
        item('filesInstall', 'Install…', 'installGame:', target='-2'),
        sep('filesSep'),
        item('filesDownload', 'Download', 'downloadSelected:', target='-2'),
        item('filesRecycle', 'Move to Bin…', 'recycle:', target='-2'),
    ]),
    context_menu('queueMenu', [
        item('queuePause', 'Pause Download', 'pauseItem:', target='-2'),
        item('queueRetry', 'Retry Download', 'retryItem:', target='-2'),
        sep('queueSep'),
        item('queueRemove', 'Remove Download', 'removeItem:', target='-2'),
    ]),
])
outlets = [(o, o) for o in ['sidebar', 'mainSplit', 'libraryPage', 'downloadsPage', 'activityPage', 'searchField', 'syncButton', 'scanButton',
                            'gogButton', 'gamesTable', 'filesOutline', 'primaryButton', 'downloadButton', 'ignoreButton', 'verifyButton',
                            'recycleButton', 'installButton', 'playButton', 'queueTable', 'pauseButton', 'retryButton', 'removeButton', 'clearButton', 'pauseAllButton',
                            'activitiesTable', 'reportView', 'statusField', 'accountField', 'progress']]
outlets.append(('window', 'mainWindow'))
win = window('mainWindow', 'GOGManager', W, H, content, extra='\n' + tb, minsize=(820, 420))
write('MainWindow.xib', document('GMMainWindowController', outlets, win + '\n' + menus))

# Preferences.xib: labels on the left, right-aligned with colons; the
# controls in a column beside them (the HIG's Preferences layout).
W, H = 560, 604
LX, LW = 20, 160    # the labels' column
CX = LX + LW + 8    # the controls'
rows = []
y = H - 38


def row_label(id, text, yy):
    rows.append(label(id, LX, yy + 1, LW, 17, text, align='right', selectable=False))


row_label('systemsLabel', 'Systems:', y)
for i, (k, t) in enumerate([('osWindows', 'Windows'), ('osMac', 'macOS'), ('osLinux', 'Linux')]):
    rows.append(check(k, CX + 90 * i, y, 86, 18, t, 'settingChanged:'))
y -= 30
row_label('languagesLabel', 'Languages:', y)
rows.append(field('languagesField', CX, y - 2, W - CX - 20, 22, 'widthSizable', placeholder='English, Deutsch', action='settingChanged:'))
y -= 20
rows.append(label('languagesNote', CX, y - 2, W - CX - 20, 14, 'Separated by commas, as GOG names them. Empty: every language.',
                  small=True, secondary=True, selectable=False))
y -= 28
row_label('filesLabel', 'Files:', y)
for i, (k, t) in enumerate([('installers', 'Installers'), ('dlc', 'DLC'), ('patches', 'Patches'), ('extras', 'Extras')]):
    rows.append(check(k, CX + 90 * i, y, 86, 18, t, 'settingChanged:'))
y -= 26
row_label('soundtracksLabel', 'Soundtracks:', y)
for i, (k, t) in enumerate([('mp3', 'MP3'), ('flac', 'FLAC'), ('wav', 'WAV'), ('ogg', 'OGG')]):
    rows.append(check(k, CX + 90 * i, y, 86, 18, t, 'settingChanged:'))
y -= 26
row_label('showLabel', 'Show:', y)
rows.append(check('showHidden', CX, y, 300, 18, 'Games hidden on GOG', 'settingChanged:'))
y -= 22
rows.append(check('showIgnored', CX, y, 300, 18, 'Ignored games', 'settingChanged:'))
y -= 22
rows.append(separator('separator1', 20, y, W - 40))
y -= 30
row_label('syncLabel', 'Sync:', y)
rows.append(popup('syncEveryPopUp', CX, y - 4, 200, 25, [('Manually', 0), ('Every 30 minutes', 30), ('Every hour', 60),
                                                         ('Every 6 hours', 360), ('Every day', 1440)], 'settingChanged:'))
y -= 28
rows.append(check('downloadAfterSync', CX, y, W - CX - 20, 18, 'Download updates and missing files after each sync', 'settingChanged:'))
y -= 22
rows.append(check('nameEveryFile', CX, y, W - CX - 20, 18, 'Name every file at each sync, for Old Installers', 'settingChanged:'))
y -= 32
row_label('parallelLabel', 'Downloads at once:', y)
rows.append(popup('parallelPopUp', CX, y - 4, 70, 25, [(str(n), n) for n in range(1, 7)], 'settingChanged:'))
y -= 22
rows.append(separator('separator2', 20, y, W - 40))
y -= 30
row_label('folderLabel', 'Installers folder:', y)
rows.append(label('folderField', CX, y + 1, W - CX - 20, 17, '', 'widthSizable'))
y -= 26
rows.append(check('allowChangesBox', CX, y, W - CX - 20, 18, 'Allow GOGManager to change this folder', 'allowChanges:'))
y -= 34
rows.append(label('allowChangesNote', CX + 18, y, W - CX - 38, 30,
                  'Downloads go into it, and reissued installers are moved into old/<date>/ in their game’s folder. Every change is logged.',
                  wrap=True, small=True, secondary=True, selectable=False))
y -= 12
rows.append(separator('separator3', 20, y, W - 40))
y -= 30
row_label('installFolderLabel', 'Install games in:', y)
rows.append(label('installFolderField', CX, y + 1, W - CX - 20 - 96, 17, '', 'widthSizable'))
rows.append(button('chooseInstallFolder', W - 20 - 90, y - 7, 90, 32, 'Choose…', 'chooseInstallFolder:', 'flexibleMinX'))
y -= 26
rows.append(check('lutrisBox', CX, y, W - CX - 20, 18, 'Hand games with only Windows installers to Lutris', 'handToLutris:'))
rows.append(label('statusField', 20, 14, W - 40, 30, '', 'widthSizable', wrap=True, small=True, secondary=True))
outlets = [(o, o) for o in ['languagesField', 'syncEveryPopUp', 'parallelPopUp', 'allowChangesBox', 'folderField', 'statusField',
                            'installFolderField', 'lutrisBox']]
outlets.append(('window', 'prefsWindow'))
write('Preferences.xib', document('GMPreferencesController', outlets,
                                  window('prefsWindow', 'Preferences', W, H, '\n'.join(rows), resizable=False)))

# GOGSignIn.xib: a sheet on the main window
W, H = 520, 214
c = '\n'.join([
    label('gogTitle', 20, H - 36, 480, 17, 'Sign the server in to GOG', bold=True, selectable=False),
    label('statusField', 20, H - 82, 480, 40, '', 'widthSizable', wrap=True, small=True),
    button('openPage', 14, H - 120, 220, 32, 'Open GOG’s Sign-In Page', 'openSignInPage:'),
    label('addressLabel', 20, 72, 480, 17, 'Address of the page GOG lands on:', selectable=False),
    field('addressField', 20, 46, 480, 22, 'widthSizable', placeholder='https://embed.gog.com/on_login_success?origin=client&code=…'),
    button('cancelButton', W - 214, 4, 100, 32, 'Cancel', 'cancel:', 'flexibleMinX', escape_key=True),
    button('signInButton', W - 112, 4, 100, 32, 'Sign In', 'signIn:', 'flexibleMinX', key='&#13;'),
])
outlets = [(o, o) for o in ['addressField', 'statusField', 'signInButton', 'cancelButton']] + [('window', 'gogWindow')]
write('GOGSignIn.xib', document('GMGOGSignInController', outlets, window('gogWindow', 'Sign In to GOG', W, H, c, resizable=False)))

# InstallSheet.xib: a sheet on the main window
W, H = 620, 460
c = '\n'.join([
    label('headField', 20, H - 36, W - 40, 17, 'Install', 'widthSizable flexibleMinY', bold=True, selectable=False),
    label('whereField', 20, H - 56, W - 40, 14, '', 'widthSizable flexibleMinY', small=True, secondary=True),
    table('stepsTable', 20, 214, W - 40, H - 56 - 8 - 214, [('on', '', 22, 'center'), ('step', 'Step', 350), ('state', 'State', 197)],
          multiple=False, hscroll=False, cell_classes={'on': 'check'}),
    label('notesField', 20, 98, W - 40, 108, '', 'widthSizable flexibleMaxY', wrap=True, small=True, secondary=True),
    label('statusField', 20, 74, W - 40, 16, '', 'widthSizable flexibleMaxY', small=True),
    bar('progressBar', 20, 56, W - 40, 12, 'widthSizable flexibleMaxY'),
    button('showLogButton', 14, 4, 110, 32, 'Show Log', 'showLog:', 'flexibleMaxX'),
    button('showFolderButton', 126, 4, 120, 32, 'Show Folder', 'showFolder:', 'flexibleMaxX'),
    button('skipVerifyButton', W - 214 - 136, 4, 134, 32, 'Skip Verifying', 'skipVerifying:', 'flexibleMinX'),
    button('cancelButton', W - 214, 4, 100, 32, 'Cancel', 'cancel:', 'flexibleMinX', escape_key=True),
    button('goButton', W - 112, 4, 100, 32, 'Install', 'go:', 'flexibleMinX', key='&#13;'),
])
outlets = [(o, o) for o in ['headField', 'whereField', 'stepsTable', 'notesField', 'statusField', 'progressBar', 'goButton', 'cancelButton',
                            'skipVerifyButton', 'showLogButton', 'showFolderButton']] + [('window', 'installWindow')]
write('InstallSheet.xib', document('GMInstallSheetController', outlets, window('installWindow', 'Install', W, H, c, resizable=False)))

# ConnectPanel.xib (owned by the app delegate)
W, H = 480, 206
c = '\n'.join([
    label('connectTitle', 20, H - 36, 440, 17, 'Connect to a GOGManager server', bold=True, selectable=False),
    label('serverLabel', 20, H - 69, 110, 17, 'Server address:', align='right', selectable=False),
    field('serverField', 136, H - 71, 324, 22, 'widthSizable', placeholder='http://localhost:8080/'),
    label('connectStatusField', 20, H - 118, 440, 34, '', 'widthSizable', wrap=True, small=True),
    label('codeField', 20, 58, 280, 24, ''),
    button('openPageButton', 300, 52, 166, 32, 'Open Sign-In Page', 'openSignInPage:', 'flexibleMinX'),
    button('cancelConnectButton', W - 214, 4, 100, 32, 'Cancel', 'cancelConnect:', 'flexibleMinX', escape_key=True),
    button('connectButton', W - 112, 4, 100, 32, 'Connect', 'connect:', 'flexibleMinX', key='&#13;'),
])
outlets = [(o, o) for o in ['serverField', 'connectStatusField', 'codeField', 'connectButton', 'cancelConnectButton', 'openPageButton']]
outlets.append(('connectPanel', 'connectWindow'))
write('ConnectPanel.xib', document('GMAppDelegate', outlets,
                                   window('connectWindow', 'Connect to Server', W, H, c, resizable=False, delegate=False)))

# MainMenu.xib: the menus in the HIG's order (the app's, File, Edit, View,
# Go, the app's own, Window, Help)
CMD_SHIFT = 'shift="YES" command="YES"'
CMD_OPT = 'option="YES" command="YES"'
CMD_CTRL = 'control="YES" command="YES"'
menus = [
    submenu('appMenu', 'GOGManager', [
        item('about', 'About GOGManager', 'orderFrontStandardAboutPanel:', target='-2'),
        item('checkForUpdatesItem', 'Check for Updates…', 'checkForUpdates:', target='appDelegate', tag=1001),
        sep('s1'),
        item('prefs', 'Preferences…', 'showPreferences:', ',', target='appDelegate'),
        sep('s2'),
        submenu('servicesMenu', 'Services', [], 'services'),
        sep('s2b'),
        item('hide', 'Hide GOGManager', 'hide:', 'h', target='-2'),
        item('hideOthers', 'Hide Others', 'hideOtherApplications:', 'h', target='-2', mods=CMD_OPT),
        item('showAll', 'Show All', 'unhideAllApplications:', target='-2'),
        sep('s3'),
        item('quit', 'Quit GOGManager', 'terminate:', 'q', target='-2'),
    ], 'apple'),
    submenu('fileMenu', 'File', [
        item('connectItem', 'Connect to Server…', 'showConnectPanel:', 'k', target='appDelegate'),
        sep('s4'),
        item('close', 'Close', 'performClose:', 'w'),
    ]),
    submenu('editMenu', 'Edit', [
        item('undo', 'Undo', 'undo:', 'z'),
        item('redo', 'Redo', 'redo:', 'Z', mods=CMD_SHIFT),
        sep('s5'),
        item('cut', 'Cut', 'cut:', 'x'),
        item('copy', 'Copy', 'copy:', 'c'),
        item('paste', 'Paste', 'paste:', 'v'),
        item('delete', 'Delete', 'delete:'),
        item('selectAll', 'Select All', 'selectAll:', 'a'),
        sep('s6'),
        submenu('findMenu', 'Find', [
            item('find', 'Find…', 'performFindPanelAction:', 'f', tag=1),
        ]),
    ]),
    submenu('viewMenu', 'View', [
        item('toggleSidebarItem', 'Hide Sidebar', 'toggleSidebar:', 's', mods=CMD_CTRL),
        sep('s7'),
        item('toggleToolbarItem', 'Hide Toolbar', 'toggleToolbarShown:', 't', mods=CMD_OPT),
        item('customizeToolbarItem', 'Customize Toolbar…', 'runToolbarCustomizationPalette:'),
        sep('s8'),
        item('fullScreenItem', 'Enter Full Screen', 'toggleFullScreen:', 'f', mods=CMD_CTRL),
    ]),
    submenu('goMenu', 'Go', [
        item('goUpdates', 'Updates', 'showPlace:', '1', tag=0),
        item('goMissing', 'Missing', 'showPlace:', '2', tag=1),
        item('goDownloaded', 'Downloaded', 'showPlace:', '3', tag=2),
        item('goAll', 'All Games', 'showPlace:', '4', tag=3),
        item('goInstalled', 'Installed', 'showPlace:', '5', tag=7),
        item('goOld', 'Old Installers', 'showPlace:', '6', tag=4),
        sep('s9'),
        item('goDownloads', 'Downloads', 'showPlace:', '7', tag=5),
        item('goActivity', 'Activity', 'showPlace:', '8', tag=6),
    ]),
    submenu('libraryMenu', 'Library', [
        item('syncItem', 'Sync', 'sync:', 'r'),
        item('syncAgainItem', 'Sync Everything Again', 'syncAgain:', 'R', mods=CMD_SHIFT),
        item('scanItem', 'Scan Folder', 'scan:'),
        item('reorganizeItem', 'Reorganize Library…', 'reorganize:'),
        sep('s10'),
        item('selectedItem', 'Download', 'downloadSelected:'),
        item('updateAllItem', 'Update All', 'updateAll:', 'U', mods=CMD_SHIFT),
        item('missingItem', 'Download All Missing', 'downloadMissing:', 'M', mods=CMD_SHIFT),
        sep('s11'),
        item('verifyItem', 'Verify Files', 'verify:'),
        item('ignoreItem', 'Ignore Game', 'ignore:'),
        item('recycleItem', 'Move Old Installers to Bin…', 'recycle:'),
        sep('s11b'),
        item('playItem', 'Play', 'play:'),
        item('showInstallItem', 'Show Install Folder', 'showInstallFolder:'),
        item('installItem', 'Install…', 'installGame:'),
        item('upgradeItem', 'Upgrade…', 'upgradeGame:'),
        item('uninstallItem', 'Uninstall…', 'uninstallGame:'),
        item('upgradeAllItem', 'Upgrade All Installed…', 'upgradeAll:'),
        sep('s12'),
        item('signInItem', 'Sign In to GOG…', 'signInToGOG:'),
        item('signOutItem', 'Sign Out of GOG…', 'signOutOfGOG:'),
    ]),
    submenu('downloadsMenu', 'Downloads', [
        item('pauseItem', 'Pause Download', 'pauseItem:'),
        item('retryItem', 'Retry Download', 'retryItem:'),
        item('removeItem', 'Remove Download', 'removeItem:'),
        sep('s13'),
        item('pauseAllItem', 'Pause All Downloads', 'pauseAll:', 'p', mods=CMD_OPT),
        item('clearDoneItem', 'Clear Finished Downloads', 'clearDone:'),
    ]),
    submenu('windowMenu', 'Window', [
        item('minimize', 'Minimize', 'performMiniaturize:', 'm'),
        item('zoom', 'Zoom', 'performZoom:'),
        sep('s14'),
        item('mainItem', 'GOGManager', 'showMainWindow:', '0', target='appDelegate'),
        sep('s15'),
        item('front', 'Bring All to Front', 'arrangeInFront:'),
    ], 'window'),
    submenu('helpMenu', 'Help', [
        item('helpItem', 'GOGManager Help', 'showHelp:', '?', target='appDelegate'),
    ], 'help'),
]
body = f'''<customObject id="appDelegate" customClass="GMAppDelegate"/>
<menu title="Main Menu" systemMenu="main" id="mainMenu">
  <items>
{chr(10).join(menus)}
  </items>
</menu>'''
doc = HEAD + '''    <customObject id="-2" userLabel="File's Owner" customClass="NSApplication">
      <connections>
        <outlet property="delegate" destination="appDelegate" id="appDelegateOutlet"/>
        <outlet property="mainMenu" destination="mainMenu" id="mainMenuOutlet"/>
      </connections>
    </customObject>
    <customObject id="-1" userLabel="First Responder" customClass="FirstResponder"/>
    <customObject id="-3" userLabel="Application" customClass="NSObject"/>
''' + body + '\n' + TAIL
write('MainMenu.xib', doc)
print('written')
