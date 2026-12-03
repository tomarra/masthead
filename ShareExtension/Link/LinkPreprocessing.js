// Safari runs this in the page before the share sheet opens and hands the result to the
// extension (NSExtensionJavaScriptPreprocessingResultsKey). Nothing is fetched.
var LinkPreprocessing = function () {};

LinkPreprocessing.prototype = {
    run: function (args) {
        var selection = window.getSelection ? String(window.getSelection()) : "";
        args.completionFunction({ title: document.title, url: document.URL, selection: selection });
    }
};

var ExtensionPreprocessingJS = new LinkPreprocessing();
