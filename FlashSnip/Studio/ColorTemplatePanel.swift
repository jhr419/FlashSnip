import SwiftUI
import AppKit

struct ColorTemplatePanel:View{
    @State var rules=ColorTemplate.saved()
    @State var current:UUID?
    @State var sample="#0485F7"
    @State private var message=""
    @FocusState private var focusName:Bool
    private var example:PinColor{PinColor(sample) ?? PinColor("#0485F7")!}
    private var selected:Int?{rules.firstIndex{$0.id==current}}
    static func open(){
        LoomWindow.present(id:"color-editor",title:"管理颜色格式",size:.init(width:759,height:561),minimum:.init(width:704,height:498)){ColorTemplatePanel()}
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:12){
                StudioTitle(title:"管理颜色格式")
                Spacer()
                RoundedRectangle(cornerRadius:5).fill(Color(nsColor:example.color)).frame(width:24,height:24)
                TextField("示例颜色",text:$sample).font(.system(.body,design:.monospaced)).frame(width:152)
                    .foregroundStyle(PinColor(sample)==nil ? Color.orange:Color.primary)
                Button("新建格式",systemImage:"plus"){add()}.disabled(rules.count>=60)
            }.padding(.trailing,17)
            Divider()
            HStack(spacing:0){
                VStack(alignment:.leading,spacing:0){
                    Text("勾选启用 · 拖动可调整顺序").font(.caption).foregroundStyle(.secondary).padding(.horizontal,14).frame(height:35)
                    List(selection:$current){
                        ForEach(rules){row in
                            HStack(spacing:9){
                                Toggle("",isOn:enabled(row)).labelsHidden().toggleStyle(.checkbox)
                                VStack(alignment:.leading,spacing:3){
                                    Text(row.label.isEmpty ? "未命名":row.label).fontWeight(.medium)
                                    Text(row.format(example)).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength:1)
                                Image(systemName:"line.3.horizontal").font(.caption2).foregroundStyle(.tertiary)
                            }.padding(.vertical,3).contentShape(Rectangle()).tag(row.id)
                            .onTapGesture(count:2){current=row.id;focusName=true}
                            .contextMenu{
                                Button("编辑"){current=row.id;focusName=true}
                                Button("复制一份"){add(row)}.disabled(rules.count>=60)
                                Button("删除",role:.destructive){remove(row.id)}.disabled(rules.count<=1)
                            }
                        }.onMove{rules.move(fromOffsets:$0,toOffset:$1)}
                    }.listStyle(.inset)
                    Divider()
                    HStack{
                        Button{adjust(-1)}label:{Image(systemName:"chevron.up")}.disabled((selected ?? 0)==0)
                        Button{adjust(1)}label:{Image(systemName:"chevron.down")}.disabled((selected ?? rules.count)>=rules.count-1)
                        Spacer()
                        Button("删除"){if let id=current{remove(id)}}.disabled(current==nil || rules.count<2)
                    }.padding(.horizontal,14).frame(height:41)
                }.frame(width:264)
                Divider()
                if let index=selected{
                    let row=rules[index]
                    ScrollView{
                        VStack(alignment:.leading,spacing:13){
                            Text("名称").fontWeight(.medium)
                            TextField("如 CSS 变量",text:edit(row,field:\.label)).focused($focusName)
                            Text("格式").fontWeight(.medium)
                            TextField("输入格式模板",text:edit(row,field:\.syntax),axis:.vertical).lineLimit(1...4).font(.system(.body,design:.monospaced))
                            HStack(spacing:10){
                                Text(row.format(example)).font(.system(size:14,weight:.medium,design:.monospaced)).textSelection(.enabled)
                                Spacer()
                                Button{Loom.paste(row.format(example))}label:{Image(systemName:"doc.on.doc")}.buttonStyle(.borderless).help("复制预览")
                            }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(Loom.blue.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
                            Divider()
                            Text("可用参数").font(.headline)
                            Text("点按参数名可追加到格式末尾。RGB、透明度和 CMYK 支持后缀。").font(.caption).foregroundStyle(.secondary)
                            Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:7){
                                ForEach(Self.fields.indices,id:\.self){i in
                                    let group=Self.fields[i]
                                    GridRow{
                                        Text(group.0).font(.callout).foregroundStyle(.secondary)
                                        HStack(spacing:7){
                                            ForEach(group.1,id:\.self){tag in
                                                Button("%"+tag){rules[index].syntax+="%"+tag}
                                                    .font(.system(size:11.5,weight:.medium,design:.monospaced)).buttonStyle(.borderless)
                                            }
                                        }
                                    }
                                }
                            }
                            Text("b  十进制 0–255     x / X  两位十六进制     h / H  一位十六进制\nf / F  保留或省略小数前的 0     %%  百分号     %Na  色名或 HEX")
                                .font(.caption).foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                        }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }else{ContentUnavailableView("选择左侧格式",systemImage:"eyedropper")}
            }
            Divider()
            HStack{
                Button("恢复默认"){rules=ColorTemplate.builtin;current=rules.first?.id}
                if !message.isEmpty{Text(message).foregroundStyle(.orange).font(.caption)}
                Spacer()
                Button("取消"){close()}.keyboardShortcut(.cancelAction)
                Button("保存"){save()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }.padding(.horizontal,18).frame(height:54)
        }.background(Color(nsColor:.windowBackgroundColor))
        .onAppear{if current==nil{current=rules.first?.id}}
    }
    static let fields=[("RGB 与透明度",["Re","Gr","Bl","Al"]),("色相 · HSL / HSV",["Hu","Sl","Li","Sb","Va"]),
                       ("CMYK",["Cy","Ma","Ye","Ke"]),("HSI",["Hi","Si","In"]),("XYZ · D65",["XyX","XyY","XyZ"]),
                       ("Lab · D50",["LabL","LabA","LabB"]),("Oklab / Oklch",["OkL","OkA","OkB","OkC","OkH"])]
    func edit(_ row:ColorTemplate,field:WritableKeyPath<ColorTemplate,String>)->Binding<String>{
        Binding(get:{(rules.first(where:{$0.id==row.id}) ?? row)[keyPath:field]},set:{s in
            if let n=rules.firstIndex(where:{$0.id==row.id}){rules[n][keyPath:field]=s}
        })
    }
    func enabled(_ row:ColorTemplate)->Binding<Bool>{
        Binding(get:{rules.first(where:{$0.id==row.id})?.enabled ?? false},set:{value in
            if let i=rules.firstIndex(where:{$0.id==row.id}){rules[i].enabled=value}
        })
    }
    func adjust(_ n:Int){
        guard let i=selected,rules.indices.contains(i+n) else{return}
        rules.swapAt(i,i+n)
    }
    func add(_ base:ColorTemplate?=nil){
        let rule=ColorTemplate(label:base.map{$0.label+" 副本"} ?? "CSS 变量",syntax:base?.syntax ?? "--brand: #%ReX%GrX%BlX;")
        rules.append(rule);current=rule.id;focusName=true
    }
    func remove(_ id:UUID){
        guard rules.count>1 else{return}
        rules.removeAll{$0.id==id}
        if current==id{current=rules.first?.id}
    }
    func save(){
        guard ColorTemplate.valid(rules),let data=try? JSONEncoder().encode(rules) else{message="至少启用一项，名称限 32 字，格式限 400 字且不可为空。";return}
        let d=UserDefaults.standard
        let old=ColorTemplate.active()
        let id=old[max(0,d.integer(forKey:"loomColorFormat"))%old.count].id
        d.set(data,forKey:ColorTemplate.key)
        d.set(rules.filter(\.enabled).firstIndex{$0.id==id} ?? 0,forKey:"loomColorFormat")
        close()
    }
    func close(){LoomWindow.active["color-editor"]?.window?.performClose(nil)}
}
