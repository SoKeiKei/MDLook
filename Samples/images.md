# Local Images

This image uses a local relative path and should render:

![Local sample](assets/sample.svg)

This image uses Chinese characters and a space in the filename:

![中文 sample](assets/示例 图片.svg)

This image is missing and should become a lightweight placeholder:

![Missing sample](assets/missing.png)

This remote image should be blocked by default:

![Remote sample](https://upload.wikimedia.org/wikipedia/commons/4/48/Markdown-mark.svg "Remote Markdown logo")

Images in a parent folder and HTML images with a size should also render:

![App window](../Assets/README/app-window.png)

<img src="assets/sample.svg" width="80"> inline with text
