import SwiftUI
import AppKit

struct FormulaControls:View{
    @ObservedObject var model:ReadingSession
    var body:some View{
        HStack(spacing:8){
            Picker("显示方式",selection:$model.formulaView){
                Text("公式与图像").tag(0);Text("仅图像").tag(1);Text("仅公式").tag(2)
            }.pickerStyle(.segmented).labelsHidden().frame(width:234)
            .onChange(of:model.formulaView){_,choice in
                if choice==0,let window=LoomWindow.active["reader-"+model.id.uuidString]?.window,window.frame.width<865{
                    var rect=window.frame;rect.origin.x-=0.5*(926-rect.width);rect.size.width=926
                    window.setFrame(window.constrainFrameRect(rect,to:window.screen),display:true,animate:true)
                }
            }
            Spacer()
            Menu{
                Button("自动分行识别"){model.splitFormulas=true;model.load(force:true)}
                Button("作为一条公式识别"){model.splitFormulas=false;model.load(force:true)}
                Button("新增空白公式"){model.addFormula();model.formulaView=2}
                if !model.allFormulas{
                    Button("清理源码空格"){model.updateFormula(FormulaReader.cleaned(model.formula))}
                }
                Divider()
                Button("减小字号"){model.fontSize=max(10,model.fontSize-1)}
                Button("增大字号"){model.fontSize=min(36,model.fontSize+1)}
            }label:{Label("识别选项",systemImage:"line.3.horizontal.decrease")}.fixedSize().disabled(model.busy)
            Button("打开 Word 副本…"){model.exportFormula("docx",open:true)}.disabled(model.formulaArt==nil)
        }.padding(.horizontal,16).frame(height:43)
    }
}

struct FormulaPanel:View{
    @ObservedObject var model:ReadingSession
    @State private var preview=true
    @State private var code=true
    var body:some View{
        HStack(spacing:0){
            VStack(spacing:0){
                HStack{
                    Button{preview.toggle();if !preview{code=true}}label:{Image(systemName:preview ? "chevron.down":"chevron.right").frame(width:14)}
                    Text(model.allFormulas ? "全部公式 · \(model.formulaRows.count)":"公式预览").fontWeight(.medium)
                    Spacer()
                    if model.composing{ProgressView().controlSize(.small)}
                    Button("复制图片"){model.copyFormula(.picture)}.disabled(model.formulaArt==nil)
                }.font(.system(size:12)).padding(.horizontal,12).buttonStyle(.borderless).frame(height:40)
                Divider()
                if preview{
                    ZStack{
                        Color.white
                        if let art=model.formulaArt ?? model.lastArt{
                            if model.allFormulas && model.formulaParts.count>3{
                                ScrollView{VStack(spacing:3){
                                    ForEach(model.formulaParts.indices,id:\.self){n in
                                        let item=model.formulaParts[n]
                                        Image(nsImage:item.image).resizable().scaledToFit().frame(maxHeight:item.image.size.height*1.4)
                                    }
                                }.padding(10).frame(maxWidth:.infinity)}
                            }else{Image(nsImage:art.image).resizable().scaledToFit().padding(10)}
                        }else if !model.busy && !model.composing{
                            Text(model.allFormulas ? "选择单条公式检查内容":"在下方输入或修改 LaTeX").font(.callout).foregroundStyle(.gray)
                        }
                    }.frame(minHeight:60,idealHeight:180,maxHeight:.infinity)
                    Divider()
                }
                if !model.formulaError.isEmpty{
                    Text(model.formulaError).lineLimit(2).foregroundStyle(.orange).font(.caption).padding(.horizontal,8).padding(.vertical,5)
                    Divider()
                }
                HStack(spacing:6){
                    Button{code.toggle();if !code{preview=true}}label:{Image(systemName:code ? "chevron.down":"chevron.right").frame(width:14)}
                    Text(model.allFormulas ? "源码 · 只读":"LaTeX 源码").font(.system(size:12,weight:.medium))
                    Spacer(minLength:4)
                    Picker("定界符",selection:$model.delimiter){
                        ForEach(FormulaDelimiter.allCases){m in Text(m.title).tag(m.rawValue)}
                    }.labelsHidden().frame(width:130)
                    .onChange(of:model.delimiter){_,n in UserDefaults.standard.set(n,forKey:"loomFormulaDelimiter")}
                    Button{model.copyFormula(.latex)}label:{Image(systemName:"doc.on.doc")}.help("复制带定界符的 LaTeX")
                }.buttonStyle(.borderless).padding(.horizontal,12).frame(height:40)
                if code{
                    Divider()
                    FormulaField(model:model).id(model.formulaSelection)
                        .frame(minWidth:263,maxWidth:.infinity,minHeight:60,idealHeight:168,maxHeight:.infinity)
                }else{Spacer(minLength:0).frame(height:0)}
            }.frame(minWidth:266,maxWidth:.infinity)
            if model.formulaRows.count>1{
                Divider()
                VStack(spacing:0){
                    Button{model.chooseFormula(nil)}label:{
                        Label("全部公式",systemImage:"square.stack.3d.up").font(.callout).frame(maxWidth:.infinity,minHeight:40)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).background(model.allFormulas ? Loom.blue.opacity(0.13):Color.clear)
                    Divider()
                    ScrollView{
                        LazyVStack(spacing:5){
                            ForEach(Array(model.formulaRows.enumerated()),id:\.element.id){n,entry in
                                Button{model.chooseFormula(entry.id)}label:{
                                    VStack(alignment:.leading,spacing:5){
                                        Text(String(format:"%02d",n+1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        if let art=model.formulaCache[entry.source]{
                                            Image(nsImage:art.image).resizable().scaledToFit().frame(maxWidth:.infinity,minHeight:28,maxHeight:49).background(Color.white).clipShape(RoundedRectangle(cornerRadius:3))
                                        }else{Text(entry.source.isEmpty ? "待校正":entry.source).font(.caption.monospaced()).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)}
                                    }.padding(7).contentShape(Rectangle())
                                    .background(RoundedRectangle(cornerRadius:7).fill(model.formulaSelection==entry.id ? Loom.blue.opacity(0.18):Color.clear))
                                }.buttonStyle(.plain).help(entry.source)
                                .contextMenu{Button("删除公式",role:.destructive){model.deleteFormula(entry.id)}}
                            }
                        }.padding(6)
                    }
                }.frame(width:129)
            }
        }
    }
}
