<p style="background:url(javascript:alert('style'))">inline style</p>

<div class="js-dangerous" data-action="steal" id="toolbar">class and data attributes</div>

<a href="https://example.com" target="_blank" rel="opener" onclick="x()">target and rel</a>

<img src="https://example.com/a.png" srcset="javascript:alert(1) 1x">

<a href="https://example.com" style="position:fixed;top:0;left:0;width:100%;height:100%">overlay</a>

<div id="user-content-already">already prefixed id</div>

<p title="a &quot;quoted&quot; <title>">attribute escaping</p>

<blockquote cite="javascript:alert(1)">cite protocol</blockquote>

<img longdesc="javascript:alert(1)" src="a.png">

<a href="//evil.example/protocol-relative">protocol relative</a>

<a href="https://example.com/&quot;onmouseover=&quot;alert(1)">quote breaking</a>

<details ontoggle="alert('toggle')" open><summary>ontoggle</summary>x</details>

<video src="x" onerror="alert(1)" poster="javascript:alert(1)" autoplay></video>
