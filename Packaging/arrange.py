"""Write Finder data directly to our newly mounted DMG. Requires ds-store and mac-alias."""
from ds_store import DSStore
from mac_alias import Alias
from pathlib import Path
from sys import argv
volume=Path(argv[1]).resolve()
files={"FlashSnip.app":(155,198),"Applications":(517,198),"说明与许可":(139,367)}
bg=volume/'.background/install.tiff'
if not (volume/'Applications').is_symlink() or not bg.is_file() or not all((volume/f).exists() for f in files):
    raise SystemExit('Incomplete staging directory')
view=dict(backgroundType=2,backgroundImageAlias=Alias.for_file(str(bg)).to_bytes(),
          arrangeBy='none',showIconPreview=False,showItemInfo=False,
          iconSize=84.0,textSize=13.0,gridSpacing=100.0,gridOffsetX=0.0,gridOffsetY=0.0,
          labelOnBottom=True,viewOptionsVersion=1,scrollPositionX=0.0,scrollPositionY=0.0)
window=dict(WindowBounds='{{280, 160}, {672, 470}}',ShowStatusBar=False,
            ShowToolbar=False,ShowPathbar=False,ShowTabView=False,ShowSidebar=False,
            ShowPreviewPane=False,ContainerShowSidebar=False,SidebarWidth=0)
with DSStore.open(str(volume/'.DS_Store'),'w+') as db:
    db['.']['vSrn']=('long',1)
    db['.']['icvl']=('type',b'icnv')
    db['.']['bwsp']=window
    db['.']['icvp']=view
    for name,coords in files.items():
        db[name]['Iloc']=coords
with DSStore.open(str(volume/'.DS_Store'),'r') as db:
    for name,coords in files.items():
        assert tuple(db[name]['Iloc'])==coords
    assert db['.']['icvp']['backgroundImageAlias']==view['backgroundImageAlias']
    assert db['.']['bwsp']['WindowBounds']==window['WindowBounds']
