const amountInput = document.getElementById('amount');
const amountVal = document.getElementById('amountVal');
const feeRateInput = document.getElementById('feeRate');
const feeRateVal = document.getElementById('feeRateVal');
const yearDaysGroup = document.getElementById('yearDaysGroup');
const daysGroup = document.getElementById('daysGroup');
const customDays = document.getElementById('customDays');
const results = document.getElementById('results');
const formulaNote = document.getElementById('formulaNote');

function getCookie(name) {
    const match = document.cookie.match(new RegExp('(?:^|; )' + encodeURIComponent(name) + '=([^;]*)'));
    return match ? decodeURIComponent(match[1]) : null;
}

function setCookie(name, value, days = 365) {
    const expires = new Date(Date.now() + days * 864e5).toUTCString();
    document.cookie = `${encodeURIComponent(name)}=${encodeURIComponent(value)}; expires=${expires}; path=/`;
}

function loadSavedCustomRate() {
    const saved = getCookie('customRate');
    if (saved !== null) {
        const parsed = Number(saved);
        if (!isNaN(parsed) && isFinite(parsed) && parsed >= 0) {
            return parsed;
        }
    }
    return 1.75;
}

const baseFeeRate = 0.00001; // 0.001‰ = 0.00001 (十万分之一)
const annualRates = [1.00, 1.25, 1.50, null]; // null = 自定义
const dayValues = [1, 2, 3, 4, 5, 6, 7, 14, 28, 91, 182];
let customRate = loadSavedCustomRate();
let customRateRaw = customRate.toFixed(3);
let customRateValid = true;

let selectedDays = dayValues[0];

function renderDaysButtons() {
    dayValues.forEach((days) => {
        const btn = document.createElement('button');
        btn.dataset.value = days;
        btn.textContent = days;
        if (days === selectedDays) {
            btn.classList.add('active');
        }
        daysGroup.insertBefore(btn, customDays);
    });
}

function formatMoney(value) {
    return value.toLocaleString('zh-CN', { minimumFractionDigits: 2, maximumFractionDigits: 4 });
}

function getFeeDays(days) {
    if (days === 7) return 5;
    if (days === 14) return 10;
    if (days === 28) return 20;
    if (days === 91 || days === 182) return 30;
    return days;
}

function validateCustomRate(value) {
    const raw = String(value).trim();
    customRateRaw = raw;
    if (raw === '') {
        customRateValid = false;
        return false;
    }
    const parsed = Number(raw);
    if (isNaN(parsed) || !isFinite(parsed) || parsed < 0) {
        customRateValid = false;
        return false;
    }
    customRate = parsed;
    customRateValid = true;
    setCookie('customRate', customRate.toString());
    return true;
}

function getYearDays() {
    const active = yearDaysGroup.querySelector('button.active');
    return active ? Number(active.dataset.value) : 365;
}

function calc() {
    const amountWan = Number(amountInput.value); // 万
    const amount = amountWan * 10000; // 元
    const feeDiscount = Number(feeRateInput.value) / 100;
    const feeRate = baseFeeRate * feeDiscount;
    const days = selectedDays;
    const yearDays = getYearDays();
    const feeDays = getFeeDays(days);

    const html = annualRates.map((rate) => {
        let rateLabel, rateValue;
        let isCustom = false;
        if (rate === null) {
            isCustom = true;
            rateLabel = `自填 <input type="text" class="custom-input" id="customRate" value="${customRateRaw}" placeholder="1.750">%`;
            rateValue = customRate;
        } else {
            rateLabel = `${rate.toFixed(3)}%`;
            rateValue = rate;
        }

        if (isCustom && !customRateValid) {
            return `
                <div class="result-card">
                    <h3>年化 ${rateLabel}</h3>
                    <div class="error-message">错误：请输入有效数字</div>
                </div>
            `;
        }

        const interest = amount * (rateValue / 100) * days / yearDays;
        const interestPerWan = 10000 * (rateValue / 100) * days / yearDays;
        const dailyInterest = interest / days;
        const fee = amount * feeRate * feeDays;
        const final = interest - fee;
        const final_rate = final / interest

        return `
            <div class="result-card">
                <h3>年化 ${rateLabel}</h3>
                <div class="result-item"><span>1万x${days}天</span><span class="num">${formatMoney(interestPerWan)} 元</span></div>
                <div class="result-item"><span>${amountWan}万日息</span><span class="num">${formatMoney(dailyInterest)} 元</span></div>
                <div class="formula formula-main">
                    ${amountWan}万x${days}天 = ${amountWan}万×${rateValue.toFixed(3)}%×${days}/${yearDays} = ${formatMoney(interest)}元
                </div>
                <div class="formula">
                    手续费=${amountWan}万×0.001‰×${Number(feeRateInput.value)}%×${feeDays}天=${formatMoney(fee)}元
                </div>
                <div class="formula formula-main">
                    收益 = ${formatMoney(interest)}元 - ${formatMoney(fee)}元 = ${formatMoney(final)}元 (${(final_rate * 100).toFixed(0)}%)
                </div>
            </div>
        `;
    }).join('');

    results.innerHTML = html;

    if (formulaNote) {
        formulaNote.innerHTML = `
            <span>计算公式：</span>
            <span>利息 = 成交金额 × 年化利率 × 计息天数 / ${yearDays}</span>
            <span>手续费 = 成交金额 × 0.001‰ × 折扣 × ${feeDays}天</span>
            <span>- 7天为5，14天为10，28天为20，91和182天为30</span>
        `;
    }

    const customRateInput = document.getElementById('customRate');
    if (customRateInput) {
        customRateInput.addEventListener('change', (e) => {
            validateCustomRate(e.target.value);
            calc();
        });
    }
}

amountInput.addEventListener('input', () => {
    amountVal.textContent = amountInput.value;
    calc();
});

feeRateInput.addEventListener('input', () => {
    feeRateVal.textContent = feeRateInput.value;
    calc();
});

yearDaysGroup.addEventListener('click', (e) => {
    if (e.target.tagName === 'BUTTON') {
        yearDaysGroup.querySelectorAll('button').forEach(btn => btn.classList.remove('active'));
        e.target.classList.add('active');
        calc();
    }
});

daysGroup.addEventListener('click', (e) => {
    if (e.target.tagName === 'BUTTON') {
        selectedDays = Number(e.target.dataset.value);
        customDays.value = '';
        daysGroup.querySelectorAll('button').forEach(btn => btn.classList.remove('active'));
        e.target.classList.add('active');
        calc();
    }
});

customDays.addEventListener('input', () => {
    const val = Number(customDays.value);
    if (val > 0) {
        selectedDays = val;
        daysGroup.querySelectorAll('button').forEach(btn => btn.classList.remove('active'));
        calc();
    }
});

customDays.addEventListener('change', () => {
    const val = Number(customDays.value);
    if (val > 0) {
        selectedDays = val;
        daysGroup.querySelectorAll('button').forEach(btn => btn.classList.remove('active'));
        calc();
    }
});

renderDaysButtons();
calc();
