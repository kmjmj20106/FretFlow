import FretCore
import SwiftUI

@MainActor
enum TabPDF {
    static func render(score: TabScore, title: String, track: String) throws -> Data {
        let width: CGFloat = 595.28
        let height: CGFloat = 841.89
        let scale: CGFloat = 0.82
        let rowSpacing: CGFloat = 11
        let rowHeight = TabMeasure.height(strings: score.instrument.stringNames.count, scale: scale)
        let rowsPerPage = Int((height - 152) / (rowHeight + rowSpacing))
        let perSystem = score.measuresPerSystem
        let perPage = rowsPerPage * perSystem
        let measures = score.measureCount
        let pageCount = (measures + perPage - 1) / perPage
        let grouped = Dictionary(grouping: score.notes) { $0.tick / score.ticksPerBar }

        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &paper, [
                kCGPDFContextTitle: title,
                kCGPDFContextCreator: "FretFlow"
              ] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }

        for page in 0..<pageCount {
            autoreleasepool {
                let first = page * perPage
                let end = min(measures, first + perPage)
                let content = VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: page == 0 ? 29 : 14, weight: .regular, design: .serif))
                        .lineLimit(1).frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        Text("\(track) 타브").lineLimit(1)
                        Text(score.bpm.formatted(.number.precision(.fractionLength(0...1))) + " BPM")
                        Text("\(score.beatsPerBar)/4")
                        Text(score.instrument.stringNames.joined(separator: " "))
                            .fontDesign(.monospaced)
                    }
                    .font(.system(size: 9, design: .serif)).foregroundStyle(Color(white: 0.28))
                    .padding(.top, 9)
                    .padding(.bottom, 13)
                    VStack(spacing: rowSpacing) {
                        ForEach(Array(stride(from: first, to: end, by: perSystem)), id: \.self) { system in
                            HStack(spacing: 0) {
                                ForEach(system..<system + perSystem, id: \.self) { bar in
                                    Group {
                                        if bar < end {
                                            TabMeasure(bar: bar, beatsPerBar: score.beatsPerBar, instrument: score.instrument,
                                                       notes: grouped[bar, default: []],
                                                       carriedNotes: grouped[bar - 2, default: []] + grouped[bar - 1, default: []],
                                                       scale: scale, printing: true, systemStart: bar == system)
                                        } else {
                                            Color.clear.frame(height: rowHeight)
                                        }
                                    }
                                    .frame(width: (width - 76) / CGFloat(perSystem))
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Text("마디 \(first + 1)–\(end)")
                        Spacer()
                        Text("\(page + 1) / \(pageCount)")
                    }
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(white: 0.32))
                }
                .padding(.horizontal, 38)
                .padding(.top, 34)
                .padding(.bottom, 29)
                .frame(width: width, height: height)
                .foregroundStyle(Color.black)
                .background(Color.white)
                .environment(\.colorScheme, .light)

                let renderer = ImageRenderer(content: content)
                renderer.render { _, draw in
                    context.beginPDFPage(nil)
                    draw(context)
                    context.endPDFPage()
                }
            }
        }
        context.closePDF()
        guard data.length > 0 else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
