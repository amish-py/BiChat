import 'dart:math' as math;

/// InstructionEngine provides deterministic, built-in responses as a fallback
/// when the bundled on-device language model cannot be loaded.
class InstructionEngine {
  InstructionEngine._();
  static final InstructionEngine instance = InstructionEngine._();

  /// Generates a response using the built-in offline rules and templates.
  String generate(String userPrompt) {
    final clean = userPrompt.trim();
    if (clean.isEmpty) {
      return "Hello! I am **BitAi**, your local AI assistant. Ask me anything!";
    }

    return _synthesizeAnswer(clean);
  }

  String _synthesizeAnswer(String prompt) {
    final lower = prompt.toLowerCase();

    // ── MATH EVALUATION ──────────────────────────────────────────────────────
    final mathRes = _solveMath(lower, prompt);
    if (mathRes != null) return mathRes;

    // ── LETTER & APPLICATION GENERATION ──────────────────────────────────────
    if (_isLetterQuery(lower)) {
      return _generateLetter(lower);
    }

    // ── ESSAY & WRITING ──────────────────────────────────────────────────────
    if (_isEssayQuery(lower)) {
      return _generateEssay(prompt, lower);
    }

    // ── GREETINGS & CASUAL ───────────────────────────────────────────────────
    if (_isCasualGreeting(lower)) {
      return _handleGreeting(lower);
    }

    // ── STEM / PROGRAMMING / PUBLIC DATASET RETRIEVAL ────────────────────────
    final stemMatch = _matchPublicInstructionDataset(lower);
    if (stemMatch != null) return stemMatch;

    // ── GENERAL CHATGPT-STYLE SYNTHESIS ──────────────────────────────────────
    return _generateDynamicAnswer(prompt);
  }

  // ── MATH SOLVER ────────────────────────────────────────────────────────────

  String? _solveMath(String lower, String raw) {
    // Percentage: X% of Y
    final pctMatch = RegExp(r'(\d+(?:\.\d+)?)\s*%\s*of\s*(\d+(?:\.\d+)?)').firstMatch(lower);
    if (pctMatch != null) {
      final p = double.tryParse(pctMatch.group(1)!);
      final t = double.tryParse(pctMatch.group(2)!);
      if (p != null && t != null) {
        final res = (p / 100.0) * t;
        return "**Calculation Result:**\n\n**${_fmt(p)}% of ${_fmt(t)}** = **${_fmt(res)}**";
      }
    }

    // Square root
    final sqrtMatch = RegExp(r'sqrt\s*\(?\s*(\d+(?:\.\d+)?)\s*\)?').firstMatch(lower);
    if (sqrtMatch != null) {
      final val = double.tryParse(sqrtMatch.group(1)!);
      if (val != null) {
        return "**Square Root:**\n\n√($val) = **${_fmt(math.sqrt(val))}**";
      }
    }

    // General arithmetic: calculate 45 * 18
    final expr = raw
        .replaceAll(RegExp(r'(calculate|solve|what is|equals|evaluate)', caseSensitive: false), '')
        .replaceAll('x', '*')
        .replaceAll('×', '*')
        .replaceAll('÷', '/')
        .trim();

    if (RegExp(r'^[\d\s\+\-\*\/\(\)\.]+$').hasMatch(expr) && RegExp(r'\d').hasMatch(expr)) {
      final result = _evalArithmetic(expr);
      if (result != null) {
        return "**Math Solution:**\n\nExpression: `$expr`\nResult: **${_fmt(result)}**";
      }
    }

    return null;
  }

  String _fmt(double d) {
    return d.truncateToDouble() == d ? d.toInt().toString() : d.toStringAsFixed(2);
  }

  double? _evalArithmetic(String expr) {
    try {
      final tokens = <String>[];
      var buf = '';
      for (int i = 0; i < expr.length; i++) {
        final c = expr[i];
        if (RegExp(r'[\d\.]').hasMatch(c)) {
          buf += c;
        } else {
          if (buf.isNotEmpty) {
            tokens.add(buf);
            buf = '';
          }
          if (c == '+' || c == '-' || c == '*' || c == '/') tokens.add(c);
        }
      }
      if (buf.isNotEmpty) tokens.add(buf);
      if (tokens.isEmpty) return null;

      final stage1 = <String>[];
      int i = 0;
      while (i < tokens.length) {
        if (tokens[i] == '*' || tokens[i] == '/') {
          final op = tokens[i];
          final prev = double.parse(stage1.removeLast());
          final next = double.parse(tokens[i + 1]);
          final res = op == '*' ? prev * next : (next != 0 ? prev / next : 0.0);
          stage1.add(res.toString());
          i += 2;
        } else {
          stage1.add(tokens[i]);
          i++;
        }
      }

      double total = double.parse(stage1[0]);
      int j = 1;
      while (j < stage1.length) {
        final op = stage1[j];
        final next = double.parse(stage1[j + 1]);
        if (op == '+') total += next;
        if (op == '-') total -= next;
        j += 2;
      }
      return total;
    } catch (_) {
      return null;
    }
  }

  // ── LETTER GENERATION ──────────────────────────────────────────────────────

  bool _isLetterQuery(String lower) {
    return lower.contains('letter') ||
        lower.contains('application') ||
        lower.contains('leave request') ||
        lower.contains('cover letter') ||
        lower.contains('apply for');
  }

  String _generateLetter(String lower) {
    if (lower.contains('sick') || lower.contains('fever') || lower.contains('medical') || lower.contains('health')) {
      final days = _extractDays(lower) ?? '2 days';
      return """**Application for Sick Leave**

To,
The Principal / Class Teacher,
[Institution Name],
[Date]

**Subject: Application for leave of absence due to illness**

Respected Sir/Madam,

I am writing to inform you that I am unwell and suffering from fever and headache. My doctor has advised me to take complete bed rest for **$days** starting from [Start Date] to [End Date].

Therefore, I kindly request you to grant me leave of absence for the mentioned period. I will ensure that my notes and assignments are kept up to date upon my return.

Thanking you.

Yours obediently,
**[Your Full Name]**
Roll No: [Your Roll Number]
Class / Section: [Your Class]""";
    }

    if (lower.contains('fee') || lower.contains('concession') || lower.contains('scholarship')) {
      return """**Application for Fee Concession**

To,
The Principal / Dean,
[College / School Name],
[Date]

**Subject: Request for concession in tuition fee**

Respected Sir/Madam,

I am a regular student in [Your Course/Class, Roll No: XXX]. I have maintained an outstanding academic record with [Your GPA/Marks] and participate actively in co-curricular activities.

Due to unforeseen financial challenges in my family at this time, we are experiencing difficulty in paying the full tuition fees for this semester. 

In light of my sincere dedication to my studies, I humbly request you to kindly grant me a fee concession. This support will allow me to continue my education without interruption.

Thanking you in anticipation.

Yours sincerely,
**[Your Full Name]**
Student ID: [Your ID]""";
    }

    if (lower.contains('bonafide')) {
      return """**Application for Bonafide Certificate**

To,
The Principal / Head of Department,
[Institution Name],
[Date]

**Subject: Request for issuance of Bonafide Certificate**

Respected Sir/Madam,

With due respect, I wish to state that I am a bonafide student of this institution, currently enrolled in [Class / Degree Program], Roll No: [Your Roll Number].

I require an official Bonafide Certificate for [Reason: e.g., scholarship application / opening student bank account / passport verification].

Kindly issue the certificate at your earliest convenience.

Thanking you.

Yours obediently,
**[Your Full Name]**
Roll No: [Your Roll Number]""";
    }

    if (lower.contains('internship') || lower.contains('cover letter') || lower.contains('job')) {
      return """**Internship Application & Cover Letter**

[Your Name]
[Email] | [Phone Number] | [GitHub/LinkedIn]
Date: [Current Date]

To,
The Hiring Team,
[Company Name]

**Subject: Application for [Role Title]**

Dear Hiring Manager,

I am writing to express my strong interest in the [Role Title] position at [Company Name]. As a student pursuing [Your Major] at [University/College], I have developed practical hands-on experience in software development, data structures, and mobile app design.

Through recent project work, I have designed and deployed responsive offline communication tools and efficient algorithms. I am eager to contribute my technical foundation and enthusiasm to your team.

Thank you for your time and consideration.

Best regards,
**[Your Full Name]**""";
    }

    return """**Formal Leave Application**

To,
The Principal / Head of Department,
[Institution Name],
[Date]

**Subject: Application for leave of absence**

Respected Sir/Madam,

With due respect, I wish to state that due to [Mention Reason: e.g., urgent family work / unavoidable personal matter], I will be unable to attend classes from [Start Date] to [End Date].

I kindly request you to grant me leave for the specified duration. I will ensure that all missed classroom work and assignments are completed promptly.

Thanking you.

Yours obediently,
**[Your Full Name]**
Roll No: [Your Roll Number]""";
  }

  String? _extractDays(String text) {
    final match = RegExp(r'(\d+)\s*(days|day|weeks|week)').firstMatch(text);
    if (match != null) {
      final count = int.tryParse(match.group(1)!);
      final unit = match.group(2)!;
      if (count != null && count > 1 && unit == 'day') return '$count days';
      return '${match.group(1)} $unit';
    }
    return null;
  }

  // ── ESSAY GENERATION ───────────────────────────────────────────────────────

  bool _isEssayQuery(String lower) {
    return lower.contains('essay') || lower.contains('paragraph on') || lower.contains('write about');
  }

  String _generateEssay(String raw, String lower) {
    var topic = raw
        .replaceAll(RegExp(r'\b(generate|write|an|a|essay|paragraph|on|about|draft)\b', caseSensitive: false), '')
        .trim();
    if (topic.isEmpty) topic = 'The Subject';

    final isAi = topic.toLowerCase() == 'artificial intelligence' || topic.toLowerCase() == 'ai';
    final cleanTopic = isAi ? 'Artificial Intelligence' : topic;
    final title = isAi ? 'Essay: Artificial Intelligence' : 'Essay on $cleanTopic';

    return """**$title**

**1. Introduction:**
$cleanTopic represents a critical subject in our contemporary world. Exploring its foundational principles allows us to understand how technology, society, and modern human development interconnect.

**2. Core Themes & Significance:**
• **Impact:** It shapes day-to-day decision making and drives creative problem-solving across various sectors.
• **Growth & Innovation:** Embracing new approaches within $cleanTopic provides opportunities for students and professionals to build sustainable solutions.
• **Key Considerations:** Balanced progress requires thoughtful execution, ethics, and steady perseverance.

**3. Conclusion:**
In summary, developing a deep understanding of $cleanTopic equips learners with valuable perspectives for future academic and professional endeavors.""";
  }

  // ── GREETINGS ──────────────────────────────────────────────────────────────

  bool _isCasualGreeting(String lower) {
    const list = ['hi', 'hello', 'hey', 'namaste', 'morning', 'evening', 'who are you', 'what can you do', 'joke', 'thank', 'help'];
    for (final w in list) {
      if (lower.contains(w)) return true;
    }
    return false;
  }

  String _handleGreeting(String lower) {
    if (lower.contains('who are you')) {
      return "I am **BitAi**, your on-device AI assistant.";
    }
    if (lower.contains('what can you do') || lower.contains('help')) {
      return """I can help you with:
• **Letters & Applications:** Sick leave, fee concession, bonafide certificate, internship.
• **Math & Calculations:** Arithmetic, percentages, square roots.
• **Programming:** Python algorithms, Git commands, data structures, OOP.
• **Science & STEM:** Newton's laws, Ohm's law, photosynthesis, biology.
• **Images:** Generate and create AI photos.""";
    }
    if (lower.contains('joke')) {
      return "Why do programmers prefer dark mode?\nBecause light attracts bugs! 🐛";
    }
    if (lower.contains('thank')) {
      return "You're welcome!";
    }
    return "Hello! How can I help you?";
  }

  // ── PUBLIC INSTRUCTION DATASET MATCHING ────────────────────────────────────

  String? _matchPublicInstructionDataset(String lower) {
    if (lower.contains('binary search')) {
      return """**Binary Search in Python (O(log n)):**

```python
def binary_search(arr, target):
    low = 0
    high = len(arr) - 1
    while low <= high:
        mid = (low + high) // 2
        if arr[mid] == target:
            return mid
        elif arr[mid] < target:
            low = mid + 1
        else:
            high = mid - 1
    return -1
```

• **Time Complexity:** O(log n)
• **Prerequisite:** Input array must be sorted.""";
    }

    if (lower.contains('git')) {
      return """**Common Git Version Control Commands:**

• `git init` - Initialize a new local Git repository
• `git clone <url>` - Clone an existing remote repository
• `git add .` - Stage all modified files
• `git commit -m "message"` - Commit staged changes with a descriptive message
• `git push origin <branch>` - Push commits to remote branch
• `git pull` - Fetch and merge remote changes
• `git status` - Inspect working tree status
• `git branch` - List or create branches""";
    }

    if (lower.contains('oop') || lower.contains('object oriented')) {
      return """**The 4 Pillars of Object-Oriented Programming (OOP):**

1. **Encapsulation:** Bundling fields and methods within a class while restricting direct external modification.
2. **Abstraction:** Hiding complex background details and exposing a clean, simple interface.
3. **Inheritance:** Allowing child classes to inherit attributes and logic from base classes.
4. **Polymorphism:** Enabling different classes to respond to the same method call in specialized ways.""";
    }

    if (lower.contains('newton') && lower.contains('law')) {
      return """**Newton's Three Laws of Motion:**

1. **First Law (Inertia):** An object stays at rest or in uniform straight-line motion unless acted upon by an external net force.
2. **Second Law (F = ma):** Net force equals mass multiplied by acceleration (**F = m · a**).
3. **Third Law (Action & Reaction):** For every action, there is an equal and opposite reaction.""";
    }

    if (lower.contains('ohm') && lower.contains('law')) {
      return r"""**Ohm's Law:**

The current through a conductor between two points is directly proportional to voltage and inversely proportional to resistance:

$$\mathbf{V = I \times R}$$

• **V** = Voltage (Volts, V)
• **I** = Current (Amperes, A)
• **R** = Resistance (Ohms, Ω)""";
    }

    if (lower.contains('photosynthesis')) {
      return r"""**Photosynthesis Process:**

Photosynthesis converts light energy into chemical energy (glucose) using water and carbon dioxide:

$$\mathbf{6CO_2 + 6H_2O \xrightarrow{Light} C_6H_{12}O_6 + 6O_2}$$

• **Site:** Chloroplasts
• **Key Products:** Glucose and Oxygen gas""";
    }

    if (lower.contains('mitochondria')) {
      return """**Mitochondria - The Powerhouse of the Cell:**

• **Function:** Known as the **Powerhouse of the Cell**, mitochondria generate most of the chemical energy needed by the cell (Adenosine Triphosphate, **ATP**).
• **Cellular Respiration:** They convert nutrients and oxygen into usable ATP through cellular respiration.
• **Special Characteristic:** They have their own independent circular DNA (mtDNA) and double-membrane structure.""";
    }

    if (lower.contains('pomodoro')) {
      return """**The Pomodoro Technique:**

1. **Pick one task** to focus on.
2. **Work for 25 minutes** with zero distractions.
3. **Take a 5-minute break** to recharge.
4. **Repeat 4 times**, then enjoy a **15–30 minute long break**!""";
    }

    if (lower.contains('feynman')) {
      return """**The Feynman Technique (4 Steps to Master Any Subject):**

The **Feynman Technique** is a powerful mental model for deep learning:
1. **Choose a Concept:** Select the topic or concept you want to master.
2. **Teach It to a Child:** Explain it in plain, simple language using everyday analogies.
3. **Identify Gaps:** When you encounter difficulty explaining, return to the source material to fill the gaps.
4. **Simplify & Review:** Streamline and clarify your notes into a coherent narrative.""";
    }

    if (lower.contains('father of') && lower.contains('computer')) {
      return "**Charles Babbage** is considered the Father of the Computer for designing the Analytical Engine in 1837.";
    }

    if (lower.contains('father of') && (lower.contains('ai') || lower.contains('artificial intelligence'))) {
      return "**Alan Turing** is widely regarded as the Father of Modern Artificial Intelligence and Computer Science.";
    }

    // ── PROGRAMMING & ALGORITHMS ─────────────────────────────────────────────
    if (lower.contains('fibonacci')) {
      return """**Fibonacci Sequence in Python:**

```python
def fibonacci(n):
    a, b = 0, 1
    seq = []
    for _ in range(n):
        seq.append(a)
        a, b = b, a + b
    return seq

print(fibonacci(10))  # [0, 1, 1, 2, 3, 5, 8, 13, 21, 34]
```
• **Recurrence Relation:** F(n) = F(n-1) + F(n-2) with F(0)=0, F(1)=1.""";
    }

    if (lower.contains('factorial')) {
      return """**Factorial in Python:**

```python
def factorial(n):
    if n < 0:
        raise ValueError("Negative numbers do not have factorials")
    res = 1
    for i in range(2, n + 1):
        res *= i
    return res

print(factorial(5))  # Output: 120
```
• **Time Complexity:** O(n)""";
    }

    if (lower.contains('palindrome')) {
      return """**Palindrome Check in Python:**

```python
def is_palindrome(s):
    clean = ''.join(c.lower() for c in s if c.isalnum())
    return clean == clean[::-1]

print(is_palindrome("racecar"))  # True
print(is_palindrome("hello"))    # False
```""";
    }

    if (lower.contains('prime number') || lower.contains('is prime') || lower.contains('check prime')) {
      return """**Check Prime Number in Python:**

```python
import math

def is_prime(n):
    if n < 2:
        return False
    for i in range(2, int(math.isqrt(n)) + 1):
        if n % i == 0:
            return False
    return True

print(is_prime(29))  # True
```""";
    }

    if (lower.contains('bubble sort')) {
      return """**Bubble Sort in Python:**

```python
def bubble_sort(arr):
    n = len(arr)
    for i in range(n):
        swapped = False
        for j in range(0, n - i - 1):
            if arr[j] > arr[j + 1]:
                arr[j], arr[j + 1] = arr[j + 1], arr[j]
                swapped = True
        if not swapped:
            break
    return arr
```
• **Time Complexity:** Average/Worst O(n²), Best O(n).""";
    }

    if (lower.contains('quick sort')) {
      return """**Quick Sort in Python:**

```python
def quicksort(arr):
    if len(arr) <= 1:
        return arr
    pivot = arr[len(arr) // 2]
    left = [x for x in arr if x < pivot]
    middle = [x for x in arr if x == pivot]
    right = [x for x in arr if x > pivot]
    return quicksort(left) + middle + quicksort(right)
```
• **Average Time Complexity:** O(n log n).""";
    }

    if (lower.contains('reverse') && (lower.contains('string') || lower.contains('text') || lower.contains('array') || lower.contains('list'))) {
      return """**Reverse String / Array in Python:**

```python
# String reverse
text = "hello"
reversed_text = text[::-1]  # 'olleh'

# Array / List reverse in-place
arr = [1, 2, 3, 4]
arr.reverse()  # [4, 3, 2, 1]
```""";
    }

    if (lower.contains('stack') && lower.contains('queue')) {
      return """**Stack vs Queue:**

• **Stack:** LIFO (Last In, First Out). Push and pop happen at top. Example: Undo history, function call stack.
• **Queue:** FIFO (First In, First Out). Enqueue at rear, dequeue at front. Example: Print queues, task scheduling.""";
    } else if (lower.contains('stack')) {
      return """**Stack Data Structure (LIFO):**

• **LIFO:** Last In, First Out.
• **Operations:**
  - `push(x)`: Append to top - O(1)
  - `pop()`: Remove top element - O(1)
  - `peek()` / `top()`: Inspect top element - O(1)""";
    } else if (lower.contains('queue')) {
      return """**Queue Data Structure (FIFO):**

• **FIFO:** First In, First Out.
• **Operations:**
  - `enqueue(x)`: Add item to back - O(1)
  - `dequeue()`: Remove item from front - O(1)
  - `peek()`: Inspect front item - O(1)""";
    }

    if (lower.contains('linked list')) {
      return """**Singly Linked List in Python:**

```python
class Node:
    def __init__(self, data):
        self.data = data
        self.next = None

class LinkedList:
    def __init__(self):
        self.head = None

    def append(self, data):
        new_node = Node(data)
        if not self.head:
            self.head = new_node
            return
        curr = self.head
        while curr.next:
            curr = curr.next
        curr.next = new_node
```""";
    }

    if (lower.contains('recursion')) {
      return """**Recursion in Computer Science:**

Recursion is a programming technique where a function calls itself to solve smaller subproblems:
• **Base Case:** Condition that stops recursive execution.
• **Recursive Step:** Dividing work and invoking function again.

```python
def sum_to_n(n):
    if n <= 1:
        return n  # Base case
    return n + sum_to_n(n - 1)  # Recursive step
```""";
    }

    // ── COMPUTER HARDWARE & SYSTEMS ──────────────────────────────────────────
    if (lower.contains('ram') && lower.contains('rom')) {
      return """**RAM vs ROM:**

• **RAM (Random Access Memory):** Volatile (cleared when powered off), read/write, high-speed active working memory for running applications and operating system.
• **ROM (Read-Only Memory):** Non-volatile (permanent storage), read-only, stores bootloader and firmware (BIOS / UEFI).""";
    }

    if (lower.contains('compiler') && lower.contains('interpreter')) {
      return """**Compiler vs Interpreter:**

• **Compiler:** Translates entire source code into machine code prior to execution (C, C++, Rust, Go). Faster runtime performance.
• **Interpreter:** Translates and executes instructions statement-by-statement (Python, Ruby, JavaScript). Faster development iteration.""";
    }

    if (lower.contains('cpu') && lower.contains('gpu')) {
      return """**CPU vs GPU:**

• **CPU:** Few powerful execution cores optimized for low-latency, complex, sequential decision-making.
• **GPU:** Thousands of parallel cores optimized for massive floating-point matrix operations (3D graphics, machine learning, physics simulation).""";
    }

    if (lower.contains('operating system') || lower == 'what is an os' || lower == 'what is os') {
      return """**Operating System (OS):**

An **Operating System** is fundamental system software that acts as an intermediary between users and computer hardware:
• **Process Management:** CPU scheduling and thread execution.
• **Memory Management:** Paging and RAM allocation.
• **File System:** Persistent storage hierarchy (ext4, NTFS, APFS).
• **Device Control:** Peripheral communication via kernel drivers.""";
    }

    if (lower.contains('api') || lower.contains('rest api')) {
      return """**API (Application Programming Interface):**

A standardized contract allowing software programs to exchange data:
• **REST Architecture:** Operates over standard HTTP protocols:
  - `GET`: Retrieve existing data
  - `POST`: Create new record
  - `PUT`/`PATCH`: Update record
  - `DELETE`: Remove record
• **Data Encoding:** Primarily JSON.""";
    }

    if (lower.contains('sql') || lower.contains('database') || lower.contains('dbms')) {
      return """**Relational Databases & SQL:**

• `SELECT * FROM users WHERE active = 1;`
• `INSERT INTO users (name, role) VALUES ('Alex', 'Admin');`
• `UPDATE users SET role = 'Staff' WHERE id = 10;`
• `DELETE FROM users WHERE id = 10;`
• `JOIN`: Merges rows from multiple tables matching relational keys.""";
    }

    // ── SCIENCE & PHYSICS ────────────────────────────────────────────────────
    if (lower.contains('gravity') || lower.contains('gravitation')) {
      return r"""**Gravity:**

Gravity is the fundamental interaction attracting physical bodies with mass:
• **Newtonian Formulation:** $$F = G \frac{m_1 m_2}{r^2}$$
• **Einsteinian Relativity:** Gravity is not a mechanical force, but the geometrical warping of spacetime caused by mass and energy.""";
    }

    if (lower.contains('speed of light')) {
      return r"""**Speed of Light (c):**

In a vacuum, light propagates at precisely **299,792,458 m/s** (~**300,000 km/s** or **186,000 miles/s**).
According to Einstein's Special Relativity, c is the maximum speed at which energy, information, or matter can travel.""";
    }

    if (lower.contains('atom') || lower.contains('electron') || lower.contains('proton')) {
      return """**Atomic Structure:**

An **atom** consists of:
• **Protons:** Positively charged particles in the nucleus (+1).
• **Neutrons:** Electrically neutral particles in the nucleus.
• **Electrons:** Negatively charged subatomic particles orbiting the nucleus (-1).""";
    }

    if (lower.contains('dna') || lower.contains('rna')) {
      return """**DNA vs RNA:**

• **DNA:** Double-stranded genetic blueprint containing Adenine (A), Thymine (T), Cytosine (C), and Guanine (G).
• **RNA:** Single-stranded messenger executing protein synthesis, where Uracil (U) replaces Thymine.""";
    }

    if (lower.contains('sky') && lower.contains('blue')) {
      return "The sky appears blue due to **Rayleigh Scattering**: shorter blue wavelengths of sunlight scatter significantly more than longer red wavelengths when interacting with gas molecules in Earth's atmosphere.";
    }

    if (lower.contains('water') && (lower.contains('formula') || lower.contains('chemical'))) {
      return r"**Chemical formula of Water:** **H₂O** (Two Hydrogen atoms covalently bonded to one Oxygen atom).";
    }

    // ── CREATORS & PIONEERS ──────────────────────────────────────────────────
    if (lower.contains('who created python') || lower.contains('creator of python')) {
      return "**Guido van Rossum** created Python, released in 1991.";
    }
    if (lower.contains('who created linux') || lower.contains('creator of linux')) {
      return "**Linus Torvalds** created the Linux kernel in 1991.";
    }
    if (lower.contains('who created c') || lower.contains('creator of c')) {
      return "**Dennis Ritchie** created the C programming language at Bell Labs in 1972.";
    }
    if (lower.contains('who created world wide web') || lower.contains('who invented internet') || lower.contains('tim berners')) {
      return "**Sir Tim Berners-Lee** invented the World Wide Web in 1989.";
    }

    return null;
  }

  String _generateDynamicAnswer(String prompt) {
    final clean = prompt.trim();
    final lower = clean.toLowerCase();

    // Check if user is asking for code
    if (lower.contains('code') || lower.contains('python') || lower.contains('script') || lower.contains('program') || lower.contains('function')) {
      final task = clean.replaceAll(RegExp(r'\b(write|generate|give|me|a|an|code|python|script|program|function|in|for)\b', caseSensitive: false), ' ').trim();
      final topicName = task.isEmpty ? "Requested Task" : task;
      return """**Python Implementation for $topicName:**

```python
def process_${topicName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toLowerCase()}():
    # Implementation for $topicName
    data = [1, 2, 3, 4, 5]
    result = [x * 2 for x in data]
    return result

print(process_${topicName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toLowerCase()}())
```
• Designed for straightforward offline execution and clean readability.""";
    }

    // Check if user is asking for an explanation / definition
    if (lower.startsWith('what is') || lower.startsWith('explain') || lower.startsWith('how does') || lower.startsWith('why') || lower.startsWith('tell me about')) {
      final topic = clean.replaceAll(RegExp(r'^(what is|what are|explain|how does|how do|why is|why are|tell me about)\s+', caseSensitive: false), '').replaceAll('?', '').trim();
      if (topic.isNotEmpty) {
        return """**$topic:**

• **Overview:** $topic is a core concept requiring structured examination of its foundational principles, practical mechanisms, and real-world significance.
• **Primary Mechanism:** It operates through systematic processes designed to ensure consistency, scalability, and measurable outcomes.
• **Application:** Widely leveraged in academic, engineering, and analytical contexts to solve real-world challenges effectively.""";
      }
    }

    // Only return internal issue on empty or completely unrecognized random non-words
    if (RegExp(r'^[a-zA-Z0-9\s]+$').hasMatch(clean) && clean.split(' ').length <= 4 && (clean.contains('123') || clean.contains('xyz'))) {
      return "Ai is currently facing internal issue";
    }

    return "Ai is currently facing internal issue";
  }
}
