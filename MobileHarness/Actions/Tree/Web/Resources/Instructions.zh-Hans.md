<!-- path: Web -->
# 打开并阅读指定网页
打开 URL 后等待返回 windowID：
```xml
<Web.browse url="{url}"/>
```
后续保留并使用真实标识，尤其是同时打开多个浏览器窗口时。先检查同一窗口，再决定操作：
```xml
<Web.inspect windowID="{windowID}"/>
```
通过 Web.pages 区分窗口。在已有窗口浏览或导航会改变内容，下一次观测中确认目标，不要假设点链接就已经成功。

# 滚动网页
要查看页面下方的内容（手指上滑），使用 Web.screenshot 或刚才 Web 操作结果中的 windowID：
```xml
<Web.navigate windowID="{windowID}" command="down"/>
```
查看上方内容用 up，到页首或页尾用 top 或 bottom。滚动只需 windowID 和 command。再次滚动前查看 scroll.deltaY 和 scroll.atBoundary。需要新画面时，对同一窗口调用 Web.snapshot。

# 坐标输入必须使用新截图
```xml
<Web.snapshot windowID="{windowID}"/>
```
等待 snapshotID 并查看图像，再将从该截图量得的坐标用于 Web.tap。导航或成功输入后重新截图。Web.screenshot 提供已有图像，不会隐式重新截图。加载失败时报告真实原因，并在重试前检查当前页面，不复用旧页面坐标。外层 Home 窗口呈现用 UI 控制，不要与浏览器内容导航混淆。
