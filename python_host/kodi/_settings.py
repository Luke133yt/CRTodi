"""Add-on settings and string tables (shared by xbmcaddon and the host API)."""

import os
import re
import xml.etree.ElementTree as ET

import _ctx


def profile_dir(addon_id):
    p = os.path.join(_ctx.data_dir, 'userdata', 'addon_data', addon_id)
    try:
        os.makedirs(p, exist_ok=True)
    except OSError:
        pass
    return p


# ------------------------------------------------------------------ strings

def _unquote_po(s):
    s = s.strip()
    if s.startswith('"') and s.endswith('"'):
        s = s[1:-1]
    return s.replace('\\n', '\n').replace('\\"', '"').replace('\\\\', '\\')


def load_strings(addon_dir):
    """Parse the English strings.po of an add-on into {id: text}."""
    base = os.path.join(addon_dir, 'resources', 'language')
    candidates = []
    if os.path.isdir(base):
        pref = ['resource.language.en_gb', 'resource.language.en_us']
        names = sorted(os.listdir(base))
        candidates = [n for n in pref if n in names] + \
                     [n for n in names if n.startswith('resource.language.en')]
    for name in candidates:
        po = os.path.join(base, name, 'strings.po')
        if os.path.isfile(po):
            return _parse_po(po)
    return {}


def _parse_po(path):
    out = {}
    ctx, msgid, state = None, None, None
    try:
        with open(path, 'r', encoding='utf-8', errors='replace') as f:
            for raw in f:
                line = raw.strip()
                if line.startswith('msgctxt'):
                    m = re.search(r'#(\d+)', line)
                    ctx = int(m.group(1)) if m else None
                    msgid, state = None, 'ctxt'
                elif line.startswith('msgid'):
                    msgid = _unquote_po(line[5:])
                    state = 'id'
                elif line.startswith('msgstr'):
                    state = 'str'
                    if ctx is not None and msgid is not None:
                        out[ctx] = msgid
                elif line.startswith('"') and state == 'id' and msgid is not None:
                    msgid += _unquote_po(line)
                    if ctx is not None:
                        out[ctx] = msgid
    except OSError:
        pass
    return out


# ------------------------------------------------------------------ settings

def _text(el):
    return (el.text or '').strip() if el is not None else ''


def _label(raw, strings):
    raw = (raw or '').strip()
    if raw.isdigit():
        return strings.get(int(raw), '') or raw
    return raw


def parse_definitions(addon_dir, strings=None):
    """Return a flat, UI friendly list of setting definitions."""
    strings = strings if strings is not None else load_strings(addon_dir)
    path = os.path.join(addon_dir, 'resources', 'settings.xml')
    if not os.path.isfile(path):
        return []
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError:
        return []
    defs = []
    category = ''

    def walk(el):
        nonlocal category
        for child in list(el):
            tag = child.tag
            if tag == 'category':
                category = _label(child.get('label'), strings)
                defs.append({'id': '', 'type': 'header', 'label': category})
                walk(child)
            elif tag == 'setting':
                d = _parse_setting(child, strings)
                if d:
                    defs.append(d)
            else:
                walk(child)

    walk(root)
    return defs


def _parse_setting(el, strings):
    sid = el.get('id') or ''
    stype = (el.get('type') or '').lower()
    if not sid or stype in ('lsep', 'sep', 'fileenum', 'executebuiltin', 'launchaddon'):
        return None
    if stype == 'action':
        # Many add-ons keep internal state in hidden "action" settings that carry
        # a default (e.g. view modes): keep the default, but do not show it.
        dflt = el.get('default')
        if dflt is None:
            return None
        return {'id': sid, 'type': 'hidden', 'label': sid, 'default': dflt.strip(), 'options': []}
    label = _label(el.get('label'), strings) or sid
    legacy = el.find('default') is None and el.find('constraints') is None and \
        el.find('control') is None
    default = el.get('default')
    if default is None:
        default = _text(el.find('default'))
    options = []
    t = 'text'
    if legacy:
        if stype in ('bool',):
            t = 'bool'
        elif stype in ('number', 'slider'):
            t = 'number'
        elif stype == 'enum' or stype == 'select':
            t = 'select'
            lv = (el.get('lvalues') or '').split('|') if el.get('lvalues') else \
                (el.get('values') or '').split('|')
            options = [{'label': _label(x, strings) or x, 'value': str(i)}
                       for i, x in enumerate(lv) if x != '']
        elif stype == 'labelenum':
            t = 'select'
            vals = (el.get('values') or '').split('|')
            lv = (el.get('lvalues') or '').split('|') if el.get('lvalues') else vals
            options = [{'label': _label(lv[i], strings) if i < len(lv) else v, 'value': v}
                       for i, v in enumerate(vals) if v != '']
        elif el.get('option') == 'hidden' or stype == 'password':
            t = 'password'
        else:
            t = 'text'
    else:
        if stype == 'boolean':
            t = 'bool'
        elif stype in ('integer', 'number'):
            t = 'number'
        else:
            t = 'text'
        opts = el.find('constraints/options')
        if opts is not None:
            for o in opts.findall('option'):
                val = _text(o)
                lab = _label(o.get('label'), strings) or val
                options.append({'label': lab, 'value': val})
            if options:
                t = 'select'
        ctl = el.find('control')
        if ctl is not None and (ctl.get('type') or '') == 'edit' and \
                (ctl.get('hidden') or '').lower() == 'true':
            t = 'password'
    return {'id': sid, 'type': t, 'label': label, 'default': default or '', 'options': options}


def read_values(addon_id):
    path = os.path.join(profile_dir(addon_id), 'settings.xml')
    vals = {}
    if not os.path.isfile(path):
        return vals
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError:
        return vals
    for s in root.iter('setting'):
        sid = s.get('id')
        if not sid:
            continue
        vals[sid] = s.get('value') if s.get('value') is not None else (s.text or '')
    return vals


def write_values(addon_id, values):
    root = ET.Element('settings', {'version': '2'})
    for k in sorted(values):
        el = ET.SubElement(root, 'setting', {'id': k})
        el.text = str(values[k])
    path = os.path.join(profile_dir(addon_id), 'settings.xml')
    ET.ElementTree(root).write(path, encoding='utf-8', xml_declaration=True)


def default_values(addon_dir):
    return {d['id']: d['default'] for d in parse_definitions(addon_dir, {}) if d['id']}


def effective(addon_id, addon_dir):
    base = default_values(addon_dir)
    base.update(read_values(addon_id))
    return base
