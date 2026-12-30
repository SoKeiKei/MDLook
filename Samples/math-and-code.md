# 公式与代码 (Math & Code)

行内公式：质能方程 $E = mc^2$，二次方程的根 $x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$，集合 $\{x \in \mathbb{R} \mid x > 0\}$，价格 $5 到 $10 不受影响。

$$
f(x) = \int_{-\infty}^{\infty} \hat{f}(\xi)\,e^{2 \pi i x \xi}\,d\xi
$$

$$
\sum_{i=1}^{n} i = \frac{n(n+1)}{2}, \qquad \lim_{x \to 0} \frac{\sin x}{x} = 1, \qquad \prod_{k=1}^\infty \left(1 - \frac{1}{p_k^s}\right)^{-1}
$$

$$
A = \begin{pmatrix} a_{11} & a_{12} \\ a_{21} & a_{22} \end{pmatrix}, \quad
|x| = \begin{cases} x & \text{若 } x \ge 0 \\ -x & \text{若 } x < 0 \end{cases}
$$

$$
\begin{aligned}
(a+b)^2 &= a^2 + 2ab + b^2 \\
\nabla \cdot \vec{E} &= \frac{\rho}{\varepsilon_0}, \quad \overline{AB} \perp \widehat{CD} \\
P(A \mid B) &= \underbrace{\frac{P(B \mid A)\,P(A)}{P(B)}}_{\text{贝叶斯}}
\end{aligned}
$$

不支持的命令显示源码：$\unknowncommand{x}$

```go
// 问候
func greet(name string) error {
	fmt.Printf("你好, %s\n", name)
	return nil
}
```

```rust
fn longest<'a>(x: &'a str) -> Option<&'a str> { Some(x) /* 生命周期 */ }
```

```sql
SELECT name, COUNT(*) FROM users WHERE age >= 18 GROUP BY name; -- 统计
```

```diff
@@ -1,2 +1,2 @@
-let old = 1
+let new = 2
```
