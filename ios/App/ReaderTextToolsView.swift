// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import SigmaCore
import StorageCore
import LocalBookCore
import SourceCore
import NetworkCore
import BookSearchCore
import ContentCore

private struct ReaderTXTDocument:FileDocument{
    static var readableContentTypes:[UTType]{[.plainText,UTType(filenameExtension:"epub") ?? .data]}
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct LocatedMatch:Identifiable{
    let position:ReadingPosition
    let snippet:String
    var id:String{"\(position.chapterIndex):\(position.offset)"}
}
@MainActor struct ReaderTextToolsView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let repository:SourceRepository
    var onlineSource:SourceDocument?=nil
    var transport:AnonymousSearchTransport?=nil
    var cache:ChapterCache?=nil
    let onSelect:(ReadingPosition)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var results:[LocatedMatch]=[]
    @State private var status=""
    @State private var work:Task<Void,Never>?
    @State private var exporting=false
    @State private var confirmOnline=false
    @State private var onlineStart=1
    @State private var onlineCount=50
    @State private var onlineScript=false
    @State private var exportEPUB=false
    @State private var originalPreview=false
    @State private var document:ReaderTXTDocument?
    var body:some View{
        NavigationStack{
            List{
                Section("已保存正文搜索"){
                    TextField("搜索关键词",text:$query).submitLabel(.search).onSubmit{startSearch()}
                    Button("搜索本地及离线章节"){startSearch()}.disabled(work != nil || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Text("只搜索已导入或已下载的原始正文，不联网；若净化改变正文，定位将安全回到章首。").font(.caption).foregroundStyle(.secondary)
                }
                if onlineSource != nil && transport != nil && cache != nil && !book.isLocalBook && !chapters.isEmpty{
                    Section("在线正文搜索（分批）"){
                        Stepper("起始目录位置：\(onlineStart)",value:$onlineStart,in:1...max(1,chapters.count)).disabled(work != nil)
                        Stepper("本批最多 \(onlineCount) 章",value:$onlineCount,in:1...100).disabled(work != nil)
                        Toggle("允许 JS 正文规则",isOn:$onlineScript).disabled(work != nil)
                        Button("搜索此批在线章节"){confirmOnline=true}.disabled(work != nil || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        Text("优先使用本地与匿名缓存；未保存章节按原书源顺序访问。拒绝付费章节、跨域和登录凭证，不自动无限抓取。").font(.caption)
                    }
                }
                if book.isLocalEPUB{Section("原版排版"){Button("查看原 EPUB 排版、插图与字体"){originalPreview=true}.disabled(work != nil);Text("独立离线预览，不运行书内脚本，不请求外部资源；与文字阅读器进度分离。").font(.caption)}}
                Section("导出"){
                    if book.isLocalEPUB || book.isLocalText{Button(book.isLocalEPUB ? "原样导出导入时的 EPUB":"原样导出导入时的 TXT"){exportOriginal()}.disabled(work != nil)}
                    Button("导出 TXT"){startExport()}.disabled(work != nil || chapters.isEmpty)
                    Button("导出 EPUB"){startEPUB()}.disabled(work != nil || chapters.isEmpty)
                }
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                if !status.isEmpty{Text(status).font(.caption)}
                ForEach(results){item in
                    Button{onSelect(item.position);dismiss()}label:{
                        VStack(alignment:.leading){Text(item.position.chapterTitle).font(.headline);Text(item.snippet).font(.subheadline).foregroundStyle(.secondary)}
                    }.disabled(work != nil)
                }
            }.navigationTitle("正文搜索与导出").readerThemedNavigation()
                .confirmationDialog("授权访问此批正文？",isPresented:$confirmOnline,titleVisibility:.visible){
                    Button("搜索"){startSearch(online:true)}
                }
                .sheet(isPresented:$originalPreview){EPUBOriginalPreviewView(bookID:book.id,repository:repository)}
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .fileExporter(isPresented:$exporting,document:document,contentType:exportEPUB ? (UTType(filenameExtension:"epub") ?? .data):.plainText,defaultFilename:exportEPUB ? "阅读-正文.epub":"阅读-正文.txt"){result in
                    switch result{case .success:status="文件已导出";case .failure:status="导出未完成"}
                    document=nil
                }
        }.onDisappear{work?.cancel()}
    }
    private func body(for chapter:ChapterRecord)async throws->String?{
        if book.isLocalBook{return try await repository.localChapterText(bookID:book.id,url:chapter.url)}
        return try await repository.offlineChapter(bookID:book.id,url:chapter.url)?.text
    }
    private func startSearch(online:Bool=false){
        guard work==nil else{return}
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty,term.utf8.count<=512 else{status="请输入有效关键词";return}
        let batch=online ? Array(chapters.dropFirst(max(0,onlineStart-1)).prefix(onlineCount)):chapters
        let script=onlineScript
        let source=onlineSource,transport=transport,cache=cache
        results=[];status="搜索中"
        work=Task{@MainActor in
            defer{work=nil}
            var scanned=0,missing=0,bytes=0
            do{
                for chapter in batch{
                    try Task.checkCancellation()
                    var value=try await body(for:chapter)
                    if value==nil,online,let source,let transport,let cache,
                       chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
                       let url=URL(string:source.url),let origin=HTTPSOrigin(url){
                        let permission=SearchPermission(sourceID:source.id,origin:origin,allowScript:script)
                        do{
                            let plan=try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:permission,knownChapters:chapters)
                            value=try await ChapterLoader(transport:transport,cache:cache).load(plan).text
                        }catch is CancellationError{throw CancellationError()}
                        catch{status="在第 \(chapter.index+1) 章访问失败，已停止并保留结果";return}
                    }
                    guard let text=value else{missing+=1;continue}
                    guard text.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{status="达到扫描容量上限，已搜索 \(scanned) 章";return}
                    bytes+=text.utf8.count;scanned+=1
                    let hits=try ReaderTextTools.matches(text,query:term,limit:ReaderTextTools.maxMatches-results.count)
                    if !hits.isEmpty{
                        let digest=SHA256.hash(data:Data(text.utf8)).map{String(format:"%02x",$0)}.joined()
                        results.append(contentsOf:hits.map{hit in
                            LocatedMatch(position:ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:hit.offset,contentDigest:digest),snippet:hit.snippet)
                        })
                    }
                    if results.count>=ReaderTextTools.maxMatches{status="达到 500 条结果上限，已搜索 \(scanned) 章";return}
                }
                status="已搜索 \(scanned) 章 · 未保存 \(missing) 章 · \(results.count) 条结果"
            }catch is CancellationError{status="已取消，保留已找到的结果"}catch{status="搜索中止：正文或关键词超限，或本地读取失败"}
        }
    }
    private func exportOriginal(){
        guard work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let data:Data?
                if book.isLocalEPUB{data=try await repository.originalEPUB(bookID:book.id)}
                else{data=try await repository.originalTXT(bookID:book.id)}
                guard let data else{status="旧版导入未保存原文件，可使用重建导出或重新导入原文件";return}
                try Task.checkCancellation()
                exportEPUB=book.isLocalEPUB;document=ReaderTXTDocument(data:data);exporting=true;status="请选择保存位置"
            }catch{status="原文件读取或校验失败"}
        }
    }
    private func startEPUB(){
        guard work==nil else{return}
        status="准备 EPUB";document=nil;exportEPUB=true
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var bodies:[String:String]=[:],assets:[String:Data]=[:],bytes=0
                guard chapters.count<=4096 else{throw EPUBExportError.limit}
                for chapter in chapters{
                    try Task.checkCancellation()
                    guard let text=try await body(for:chapter),!text.isEmpty else{continue}
                    guard text.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{throw EPUBExportError.limit}
                    bodies[chapter.url]=text;bytes+=text.utf8.count
                }
                let refs=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
                for key in refs{
                    if let data=try await repository.localAsset(bookID:book.id,id:key){assets[key]=data}
                }
                let result=try BookExport.epub(book:book,chapters:chapters,bodies:bodies,assets:assets)
                try Task.checkCancellation()
                document=ReaderTXTDocument(data:result.data);exporting=true
                status=result.skipped==0 ? "请选择保存位置":"已准备 \(result.saved) 章，跳过 \(result.skipped) 章"
            }catch is CancellationError{status="已取消导出"}catch{status="EPUB 导出失败：正文/插图缺失或超出限制"}
        }
    }
    private func startExport(){
        guard work==nil else{return}
        status="准备导出";document=nil;exportEPUB=false
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var bodies:[String:String]=[:]
                for chapter in chapters{
                    try Task.checkCancellation()
                    if let text=try await body(for:chapter),!text.isEmpty{bodies[chapter.url]=text}
                }
                let result=try BookExport.plainText(book:book,chapters:chapters,bodies:bodies)
                try Task.checkCancellation()
                document=ReaderTXTDocument(data:result.data);exporting=true
                status=result.skipped==0 ? "请选择保存位置":"已准备 \(result.saved) 章，跳过 \(result.skipped) 章"
            }catch is CancellationError{status="已取消导出"}catch{status="导出失败：正文读取失败或超过 32 MiB 上限"}
        }
    }
}

@MainActor struct ReaderExportSheet:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    @State private var status=""
    @State private var work:Task<Void,Never>?
    @State private var exporting=false
    @State private var exportEPUB=false
    @State private var document:ReaderTXTDocument?
    var body:some View{
        NavigationStack{
            VStack(spacing:12){
                Button("TXT"){run(epub:false)}.buttonStyle(.borderedProminent).controlSize(.large).disabled(work != nil || chapters.isEmpty)
                Button("EPUB"){run(epub:true)}.buttonStyle(.bordered).controlSize(.large).disabled(work != nil || chapters.isEmpty)
                if work != nil{ProgressView()}
                if !status.isEmpty{Text(status).font(.footnote).multilineTextAlignment(.center)}
            }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(24)
            .navigationTitle("导出").readerThemedNavigation()
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
            .fileExporter(isPresented:$exporting,document:document,contentType:exportEPUB ? (UTType(filenameExtension:"epub") ?? .data):.plainText,defaultFilename:name){result in
                status=if case .success=result{"文件已导出"}else{"导出未完成"}
                document=nil
            }
        }.onDisappear{work?.cancel()}
        .presentationDetents([.medium])
    }
    private var name:String{
        let raw=book.title.components(separatedBy:CharacterSet(charactersIn:"/\\:\u{0}").union(.controlCharacters)).joined(separator:"_").trimmingCharacters(in:.whitespacesAndNewlines)
        let title=raw.isEmpty ? "阅读":String(raw.prefix(40))
        return title+(exportEPUB ? ".epub":".txt")
    }
    private func text(for chapter:ChapterRecord)async throws->String?{
        if book.isLocalBook{return try await repository.localChapterText(bookID:book.id,url:chapter.url)}
        return try await repository.offlineChapter(bookID:book.id,url:chapter.url)?.text
    }
    private func run(epub:Bool){
        guard work==nil else{return}
        exportEPUB=epub;document=nil;status=""
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var bodies:[String:String]=[:],assets:[String:Data]=[:]
                for chapter in chapters{
                    try Task.checkCancellation()
                    if let value=try await text(for:chapter),!value.isEmpty{bodies[chapter.url]=value}
                }
                if epub{
                    let refs=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
                    for key in refs{if let data=try await repository.localAsset(bookID:book.id,id:key){assets[key]=data}}
                }
                let result=try epub ? BookExport.epub(book:book,chapters:chapters,bodies:bodies,assets:assets):BookExport.plainText(book:book,chapters:chapters,bodies:bodies)
                try Task.checkCancellation()
                document=ReaderTXTDocument(data:result.data);exporting=true
                status=result.skipped==0 ? "请选择保存位置":"已准备 \(result.saved) 章，跳过 \(result.skipped) 章"
            }catch is CancellationError{status="已取消"}
            catch{status="没有可导出的正文"}
        }
    }
}
