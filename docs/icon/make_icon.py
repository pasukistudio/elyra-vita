import sys
MODES={
 'light':dict(bg=('#F4FBFB','#D3EFEF'),m=('#16B0B3','#08797C'),d='#FFFFFF',acc='#FFC857'),
 'dark':dict(bg=('#0F3336','#061A1C'),m=('#46D3D5','#1A9EA1'),d='#06242608'.replace('08',''),acc='#FFC857'),
 'tinted':dict(bg=('#000000','#000000'),m=('#F2F2F2','#B4B4B4'),d='#000000',acc='#8A8A8A'),
}
def A(c):  # drop-leaf
  return f'''<path d="M512 170 C512 170 262 430 262 618 A250 250 0 0 0 762 618 C762 430 512 170 512 170 Z" fill="url(#m)"/>
<path d="M512 760 C512 640 512 560 512 430" fill="none" stroke="{c['d']}" stroke-width="30" stroke-linecap="round"/>
<path d="M512 640 C450 620 410 590 385 545 M512 560 C575 540 615 510 640 465" fill="none" stroke="{c['d']}" stroke-width="26" stroke-linecap="round"/>'''
def B(c):  # heart of two leaves
  def leaf(s):
    f=lambda x:512+s*(x-512)
    return f'<path d="M512 840 C{f(300):.0f} 700 {f(190):.0f} 520 {f(260):.0f} 380 C{f(330):.0f} 250 {f(470):.0f} 280 512 400 C{f(560):.0f} 520 {f(560):.0f} 700 512 840 Z" fill="url(#m)"/>'
  return '<g transform="translate(512 580) scale(1.12) translate(-512 -600)">'+leaf(1)+leaf(-1)+f'''<path d="M512 730 L512 600" fill="none" stroke="{c['d']}" stroke-width="28" stroke-linecap="round"/><path d="M512 620 C455 630 405 595 395 520 C465 515 512 555 512 620 Z M512 620 C569 630 619 595 629 520 C559 515 512 555 512 620 Z" fill="{c['d']}"/></g>'''
def C(c):  # leaf with drop
  return f'''<g transform="rotate(-8 512 512)"><path d="M512 150 C760 300 800 560 640 760 C590 825 535 850 512 870 C489 850 434 825 384 760 C224 560 264 300 512 150 Z" fill="url(#m)" transform="rotate(0)"/>
<path d="M512 610 C512 610 430 520 430 470 A82 82 0 0 1 594 470 C594 520 512 610 512 610 Z" fill="{c['d']}"/></g>
<path d="M512 860 L512 905" stroke="url(#m)" stroke-width="30" stroke-linecap="round" transform="rotate(-8 512 512)"/>'''
for name,fn in (('A',A),('B',B),('C',C)):
  for mode,c in MODES.items():
    open(f'{name}-{mode}.svg','w').write(f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{c['bg'][0]}"/><stop offset="1" stop-color="{c['bg'][1]}"/></linearGradient><linearGradient id="m" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{c['m'][0]}"/><stop offset="1" stop-color="{c['m'][1]}"/></linearGradient></defs><rect width="1024" height="1024" fill="url(#bg)"/>{fn(c)}</svg>''')
