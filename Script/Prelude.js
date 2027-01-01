(function (invoke) {
    "use strict";
    delete globalThis.__bridgeToHost;
    const call = (method, ...args) => {
        const reply = JSON.parse(invoke(JSON.stringify({method, args})));
        if (reply.error) throw new Error(reply.error);
        return reply.value;
    };
    const names = a => Object.freeze(Object.fromEntries(a.split(' ').map(k => [k,k])));
    const actions = names('Edit Copy Pin Save QuickSave CopyOcrText Translate OcrTable OcrDocument LatexRecognition LongShot GifShot WinRoi OnlyReturnResult Print CopyQRCodeText AirDrop ImageEdit Close');
    const areas = names('SpRectScreenUnderMouse SpRectAllScreen SpRectWindowUnderMouse SpRectActiveWindow SpRectLastShotRect');
    const area = (x,y,width,height) => {
        if (![x,y,width,height].every(Number.isFinite) || width<=0 || height<=0)
            throw new RangeError("选区坐标无效。");
        return Object.freeze({__rect:true,x,y,width,height});
    };
    const requireArea = r => {
        if (!r || r.__rect!==true) throw new TypeError('请先用 genRect、genRectUnderCursor 或 getSpRect 生成选区。');
        return r;
    };
    const result = data => {
        const {type='Close',filePath='',id='',hasImage=false} = data || {};
        return Object.freeze({type,filePath,hasImage,
            saveToFile: path => id ? call("saveResult",id,path) : false,
            copy: () => id ? call("copyResult",id) : false,
            pin: () => id ? call("pinResult",id) : false});
    };
    const api = {
        genRect:area,
        getSpRect: type => {const r=call("getSpRect",type);return r ? Object.freeze(r):null;},
        genRectUnderCursor: (w,h) => Object.freeze(call("genRectUnderCursor",w,h)),
        screenShot: (action=actions.Edit) => call("screenShot",action),
        screenShotAndCopy: () => api.screenShot(actions.Copy),
        screenShotAndEdit: () => api.screenShot(actions.Edit),
        screenShotAndPin: () => api.screenShot(actions.Pin),
        screenShotAndCopyOcr: () => api.screenShot(actions.CopyOcrText),
        screenShotSync: () => result(call("screenShotSync")),
        directScreenShot:(rect,action=actions.OnlyReturnResult) => result(call("directScreenShot",requireArea(rect),action)),
        directScreenShotSpRect:(type,action=actions.OnlyReturnResult) => {
            const rect=api.getSpRect(type);
            return rect ? api.directScreenShot(rect,action):result(null);
        },
        directScreenShotAndSaveTo:(rect,path) => result(call("directScreenShotAndSaveTo",requireArea(rect),path)),
        longScreenShot:r => call("longScreenShot",requireArea(r)),
        openLongScreenShot:(x,y,w,h) => api.longScreenShot(area(x,y,w,h)),
        gifScreenShot:r => call("gifScreenShot",requireArea(r)),
        openGifScreenShot:(x,y,w,h) => api.gifScreenShot(area(x,y,w,h))
    };
    for(const name of [
        'openCustomScreenShot','setScreenShotRect','setScreenShotRectRadius','switchScreenshotMode',
        'delayScreenShot','delayScreenShotWithTips','gifShotPause','hasLongShotWidget','pinFromClipBoard','pinFromFiles',
        'pinSelectedFile','restoreLastClosedPin','closeAllPin','hideOrShowAllPin','isAllPinHide','hideOrShowPinsExceptSelected',
        'switchPinGroup','trigMousePenetration','setAllPinToRoiMode','unsetAllPinToRoiMode','saveAllPinImageTo',
        'saveAllPinImageWithDialog','destoryAllPin','translateClipboard','disableShortcuts','isDisableShortcuts',
        'moveCursorBy','toggleWindowTopmostUnderMouse','openConfigurationWindow','openDoc','runSystem',
        'runSystemSync','quit','pinText','openBoard'
    ]) api[name]=(...args)=>call(name,...args);
    globalThis.flashsnip=globalThis.pixpin=globalThis.pinloom=Object.freeze(api);
    globalThis.ShotAction=actions;
    globalThis.PixConst=areas;
    const log=(...args)=>call('log',args.map(v=>typeof v==='object' ? JSON.stringify(v):String(v)).join(' '));
    globalThis.console=Object.freeze({log,info:log,error:log,warn:log});
})(globalThis.__bridgeToHost);
