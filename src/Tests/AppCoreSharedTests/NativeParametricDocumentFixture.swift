import Foundation

/// Genuine original archives / full-image pixels, shared by document integration tests.
enum NativeParametricDocumentFixture {
    static let id = "11111111-1111-4111-8111-111111111111"
    struct Golden {
        let name: String
        let width: Int
        let height: Int
        let archive: Data
        let pixels: [UInt8]
        var samples: [Float] { pixels.map { Float($0) / 255 } }
    }
    static let goldens: [Golden] = [
        .init(name: "linear-half", width: 17, height: 13,
              archive: Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAABEAAAANAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAMAAAD+Ef//CFJhbmRTZWVkACIIAQAAAAcAAAD+Ff//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//DkxpbmVhckdyYWRpZW50ACL//xQAAKA/AAAwQAAAaEEAACRBAAAAP/4p/kNb/kROA0JsawAiAP8DSGRyACL/EAAAAAAAAAAAAAAAAAAAAAD+Gf//A0lkeAAiAP4IA2RhdAAAAP4I/jf+RX0=")!,
              pixels: Array(Data(base64Encoded: "AAAAAAMLFyU2SV50iZ+0x9gAAAABBxEfLkFUan+Vq77R4QAAAQQNGSc4TGB2jKG3ydvpAAACCRMhMUNYbYOYrsLT4/AAAAUOGik7T2N6j6W5zN3r9QACChQiM0VbcIWbsMTW5fH6AQYPGys+UWZ9kqe8zt/s9v0EChYkNkldc4ies8bY5vL7/wcRHS5AVGp/laq+0OHu+P7/CxcmOEtfdYuhtcja6PP8//8SIDBDVmyBl63B0+Lv+P7//xkoO05jeI6kuMvc6vX8////ITJFWW+Fmq/D1eXx+f7///8=")!)),
        .init(name: "radial-inverted", width: 17, height: 13,
              archive: Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAABEAAAANAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAQAAAD+Ef//CFJhbmRTZWVkACIIAQAAAAcAAAD+Ff//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//DlJhZGlhbEdyYWRpZW50ACL//yAAAARBAADQQAAA6EAAAMA/zcxMvwAAmEAAAIA+AQAAAP41/kNn/kRaA0JsawAiAP8DSGRyACL/EAAAAAAAAAAAAAAAAAAAAAD+Gf//A0lkeAAiAP4IA2RhdAAAAP4I/jf+Rkk=")!,
              pixels: Array(Data(base64Encoded: "/////////////////////////////////////////////////////ff19/v/////////////+ePKtaqsutHr/f////////nYq35bSEVVdaDP9P//////6rl7QhoHAwojUIzH9P/////nrmkrBQAAAAEfWZ7b/f////G+ezkLAAAAABNIjM34/////uGrbTcUBgUPK12a1Pr//////eO4imNLRE9rlMLr//////////bexLGprr7X8P/////////////++fX2+f7///////////////////////////8=")!)),
        .init(name: "constant-half", width: 3, height: 2,
              archive: Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAEAAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//DENvbnN0YW50RmlsbAAiBAAAAD/+Ff5Cb/5DYgNCbGsAIgD/A0hkcgAi/xAAAAAAAAAAAAAAAAAAAAAA/hn//wNJZHgAIgD+CANkYXQAAAD+CP43/kVR")!,
              pixels: Array(Data(base64Encoded: "gICAgICA")!)),
    ]
}
