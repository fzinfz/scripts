const amountInput = document.getElementById('amount');
const amountVal = document.getElementById('amountVal');
const feeRateInput = document.getElementById('feeRate');
const feeRateVal = document.getElementById('feeRateVal');
const daysGroup = document.getElementById('daysGroup');
const customDays = document.getElementById('customDays');
const results = document.getElementById('results');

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

function calc() {
    const amountWan = Number(amountInput.value); // 万
    const amount = amountWan * 10000; // 元
    const feeDiscount = Number(feeRateInput.value) / 100;
    const feeRate = baseFeeRate * feeDiscount;
    const days = selectedDays;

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

        const interest = amount * (rateValue / 100) * days / 365;
        const interestPerWan = 10000 * (rateValue / 100) * days / 365;
        const dailyInterest = interest / days;
        const fee = amount * feeRate;

        return `
            <div class="result-card">
                <h3>年化 ${rateLabel}</h3>
                <div class="result-item"><span>1万x${days}天</span><span class="num">${formatMoney(interestPerWan)} 元</span></div>
                <div class="result-item"><span>${amountWan}万日息</span><span class="num">${formatMoney(dailyInterest)} 元</span></div>
                <div class="formula formula-main">
                    ${amountWan}万x${days}天 = ${amountWan}万×${rateValue.toFixed(3)}%×${days}/365 = ${formatMoney(interest)}元
                </div>
                <div class="formula">
                    手续费=${amountWan}万×0.001‰×${Number(feeRateInput.value)}%=${formatMoney(fee)}元
                </div>
            </div>
        `;
    }).join('');

    results.innerHTML = html;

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
