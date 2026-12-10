CREATE TABLE applications AS
SELECT *
FROM read_csv_auto('<link to dataset>');

SELECT COUNT(*) AS total_applications
FROM applications;

DESCRIBE applications;

SELECT
	TARGET,
	COUNT (*) AS total_applications,
	ROUND(
		COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (),
		2
	) AS percentage
FROM applications
GROUP BY TARGET
ORDER BY TARGET;


--Find missing values in key columns
SELECT
	COUNT(*) AS total_rows,
	COUNT(*) - COUNT(AMT_INCOME_TOTAL) AS missing_income, --yearly salary
	COUNT(*) - COUNT(AMT_CREDIT) AS missing_credit, --credit amt on loan
	COUNT(*) - COUNT(AMT_ANNUITY) AS missing_annuity, --loan annuity, missing 12
	COUNT(*) - COUNT(DAYS_EMPLOYED) AS missing_employment, --days employed
	COUNT(*) - COUNT(EXT_SOURCE_1) AS missing_ext_source_1, --normalised external credit scores, missing 173378 values
	COUNT(*) - COUNT(EXT_SOURCE_2) AS missing_ext_source_2,--missing 660
	COUNT(*) - COUNT(EXT_SOURCE_3) AS missing_ext_source_3--missing 60965
FROM applications;


 --Are missing values associated with repayment difficulties?


SELECT
	CASE
		WHEN EXT_SOURCE_1 IS NULL THEN 'Missing'
		ELSE 'Available'
	END AS score_status,
	COUNT(*) AS total_applications,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM applications
GROUP BY score_status;


SELECT
    MIN(DAYS_BIRTH) AS min_birth,
    MAX(DAYS_BIRTH) AS max_birth,
    MIN(DAYS_EMPLOYED) AS min_employed,
    MAX(DAYS_EMPLOYED) AS max_employed,
    MIN(AMT_INCOME_TOTAL) AS min_income,
    MAX(AMT_INCOME_TOTAL) AS max_income,
    MIN(AMT_CREDIT) AS min_credit,
    MAX(AMT_CREDIT) AS max_credit
FROM applications;

--In the dataset, one person has aparently been employed for 1000 years... (max_employed = 365,243)

--Demonstrated below, these values belong to applicants categorised as pensioners or unemployed.

SELECT
    NAME_INCOME_TYPE,
    COUNT(*) AS total_applications,
    COUNT(*) FILTER (WHERE DAYS_EMPLOYED = 365243) AS anomalous_values,
    ROUND(100.0 * COUNT(*) FILTER (WHERE DAYS_EMPLOYED = 365243) / COUNT(*), 2) AS anomaly_pct
FROM applications
GROUP BY NAME_INCOME_TYPE
ORDER BY anomalous_values DESC;

/* 
 * Creating a new view for data cleaning
 */

CREATE OR REPLACE VIEW applications_clean AS
SELECT
	apps.*,
	DAYS_BIRTH/-365.25 AS age_years,
	CASE
		WHEN DAYS_EMPLOYED = 365243 THEN NULL 
		ELSE DAYS_EMPLOYED/-365.25
	END AS employment_years,
	CASE
		WHEN DAYS_EMPLOYED = 365243 THEN 1
		ELSE 0
	END as employment_not_applicable,
	AMT_CREDIT/NULLIF(AMT_INCOME_TOTAL,0) AS credit_income_ratio,
	AMT_ANNUITY/NULLIF(AMT_INCOME_TOTAL,0) AS annuity_income_ratio	
FROM applications AS apps;

SELECT
	COUNT(*) AS row_count,
	MIN(age_years) AS min_age_years,
	MAX(age_years) AS max_age_years,
	MIN(employment_years) AS min_employ_years,
	MAX(employment_years) AS max_employ_years,
	SUM(employment_not_applicable) AS employ_not_applic_check,
	COUNT(*) - COUNT(employment_years) AS employ_null_count,
	MIN(credit_income_ratio) AS min_credit_income_ratio,
	MAX(credit_income_ratio) AS max_credit_income_ratio, --84.74 is the highest ratio in the dataset, e.g. 84x annual salary
	MIN(annuity_income_ratio) AS min_annuity_income_ratio,
	MAX(annuity_income_ratio) AS max_annuity_income_ratio --1.88 is the max value, eg. repayment amt is 1.88x applicant income
FROM applications_clean;

SELECT
	MEAN(credit_income_ratio) AS mean_credit_income_ratio,
	MEDIAN(credit_income_ratio) AS median_credit_income_ratio,
	QUANTILE_CONT(credit_income_ratio, 0.75) AS cir_75_percentile,
	QUANTILE_CONT(credit_income_ratio, 0.90) AS cir_90_percentile,
	QUANTILE_CONT(credit_income_ratio, 0.95) AS cir_95_percentile,
	QUANTILE_CONT(credit_income_ratio, 0.99) AS cir_99_percentile,
	MAX(credit_income_ratio) AS max_credit_income_ratio,
	MEAN(annuity_income_ratio) AS mean_annuity_income_ratio,
	MEDIAN(annuity_income_ratio) AS median_annuity_income_ratio,
	QUANTILE_CONT(annuity_income_ratio, 0.75) AS air_75_percentile,
	QUANTILE_CONT(annuity_income_ratio, 0.90) AS air_90_percentile,
	QUANTILE_CONT(annuity_income_ratio, 0.95) AS air_95_percentile,
	QUANTILE_CONT(annuity_income_ratio, 0.99) AS air_99_percentile,
	MAX(annuity_income_ratio) AS max_annuity_income_ratio
FROM applications_clean;

/*
 * Exploratory data analysis
 */

/*
 * First I will group applicants by their credit-income ratio to see if there is a relationship between this ratio
 * and ability to service the loan.
 */

WITH credit_deciles AS (
	SELECT
		credit_income_ratio,
		TARGET,
		NTILE(10) OVER (
			ORDER BY credit_income_ratio
		) AS decile
	FROM applications_clean
	WHERE credit_income_ratio IS NOT NULL
)

SELECT
	decile,
	MIN(credit_income_ratio) AS min_ratio,
	MAX(credit_income_ratio) AS max_ratio,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM credit_deciles
GROUP BY decile 
ORDER BY decile;

/*
 * People in the middle deciles appear to have higher rates of difficulty than those at the low or high ends
 * Explanations:
 * a) selection bias for higher decile borrowers with high creditworthiness.
 * b) Loan amount relative to income doesn't influence ability to repay alone.
 * c) other confounding variables.
 */

--now the same analysis for the annuity-income ratio...

WITH annuity_deciles AS (
	SELECT
		annuity_income_ratio,
		TARGET,
		NTILE(10) OVER (
			ORDER BY annuity_income_ratio
		) AS decile
	FROM applications_clean
	WHERE annuity_income_ratio IS NOT NULL
)

SELECT
	decile,
	MIN(annuity_income_ratio) AS min_ratio,
	MAX(annuity_income_ratio) AS max_ratio,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM annuity_deciles
GROUP BY decile 
ORDER BY decile;

/*
 * Difficulty rate increases from 7.05% to a peak of 8.86% in the 8th decile.
 * Applicants in the 8th decile experience a roughly 26% higher rate of repayment difficulty than those in the 1st.
 */

--Now to run the same analysis on the external credit score columns...

--External credit score 1

WITH src1_deciles AS (
	SELECT
		EXT_SOURCE_1,
		TARGET,
		NTILE(10) OVER (
			ORDER BY EXT_SOURCE_1
		) AS decile
	FROM applications_clean
	WHERE EXT_SOURCE_1 IS NOT NULL
)

SELECT
	decile,
	MIN(EXT_SOURCE_1) AS min_score,
	MAX(EXT_SOURCE_1) AS max_score,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM src1_deciles
GROUP BY decile 
ORDER BY decile;

--External credit score 2

WITH src2_deciles AS (
	SELECT
		EXT_SOURCE_2,
		TARGET,
		NTILE(10) OVER (
			ORDER BY EXT_SOURCE_2
		) AS decile
	FROM applications_clean
	WHERE EXT_SOURCE_2 IS NOT NULL
)

SELECT
	decile,
	MIN(EXT_SOURCE_2) AS min_score,
	MAX(EXT_SOURCE_2) AS max_score,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM src2_deciles
GROUP BY decile 
ORDER BY decile;

--External credit score 3

WITH src3_deciles AS (
	SELECT
		EXT_SOURCE_3,
		TARGET,
		NTILE(10) OVER (
			ORDER BY EXT_SOURCE_3
		) AS decile
	FROM applications_clean
	WHERE EXT_SOURCE_3 IS NOT NULL
)

SELECT
	decile,
	MIN(EXT_SOURCE_3) AS min_score,
	MAX(EXT_SOURCE_3) AS max_score,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM src3_deciles
GROUP BY decile 
ORDER BY decile;

/*
 * In all three instances, the decile bucket has a strong negative association with repayment difficulty.
 */

--Age

WITH age_years_deciles AS (
	SELECT
		age_years,
		TARGET,
		NTILE(10) OVER (
			ORDER BY age_years
		) AS decile
	FROM applications_clean
)

SELECT
	decile,
	MIN(age_years) AS min_age,
	MAX(age_years) AS max_age,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM age_years_deciles
GROUP BY decile 
ORDER BY decile;

/*
 * Strong negative association, 20-28 age range has a difficulty rate of 11.5%. They are experiencing a 2.3x difficulty rate
 * vs. those in the 60-69 age range. Those in the latter group only have a difficulty rate of 4.9%.
 */


--Employment years

WITH employment_years_deciles AS (
	SELECT
		employment_years,
		TARGET,
		NTILE(10) OVER (
			ORDER BY employment_years
		) AS decile
	FROM applications_clean
	WHERE employment_years IS NOT NULL
)

SELECT
	decile,
	MIN(employment_years) AS min_employment_years,
	MAX(employment_years) AS max_employment_years,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM employment_years_deciles
GROUP BY decile 
ORDER BY decile;

/*
 * Strong negative association again, 11.03% of those who have only been employed for a year or less are experiencing 
 * repayment difficulties, and are experiencing a 2.5x higher difficulty rate than those in the highest decile of 
 * employment of 15 years and above. 
 * 
 * Number of employment years is strongly related to age so will need to account for that.
 */

--Income type


SELECT
	NAME_INCOME_TYPE AS income_type,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM applications_clean
GROUP BY NAME_INCOME_TYPE
ORDER BY difficulty_rate DESC;

/*
 * People on maternity have the highest difficulty rate of 40%; 8x that of pensioners, although sample size is very small for the former (n=5)
 */

/* 
 * Overall difficulty rates
 */

/*
 * Maternity leave = 40%
 * Unemployed = 36.36%
 * Working = 9.59%
 * Commercial associate = 7.48%
 * State servant = 5.75%
 * Pensioner = 5.39%
 */



--Education type


SELECT
	NAME_EDUCATION_TYPE AS education_type,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM applications_clean
GROUP BY NAME_EDUCATION_TYPE
ORDER BY difficulty_rate DESC;

/*
 * Those with only a lower secondary education attainment experienced a repayment difficulty rate of 10.93%, and have nearly a
 * 6x repayment difficulty rate vs those with an academic degree, 
 * 
 * NOTES: 
 * 	-academic degree only accounts for 164 records
 * 	-lower secondary sample size is on the low end vs the other categories at 3816.
 */

/*
 * Overall Difficulty Rates
 */

/*
 * Lower Secondary = 10.93%
 * Secondary / secondary special = 8.94%
 * Incomplete higher = 8.48%
 * Higher education = 5.36%
 * Academic degree = 1.83
 */

--Contract type


SELECT
	NAME_CONTRACT_TYPE AS contract_type,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM applications_clean
GROUP BY NAME_CONTRACT_TYPE
ORDER BY difficulty_rate DESC;

/*
 * Those with a cash loan were experiencing over 50% more repayment difficulty
 */

/*
 * Overall Difficulty Rates
 * 
 * Cash loans = 8.35%
 * Revolving loans = 5.48%
 */

--Housing Type

SELECT
	NAME_HOUSING_TYPE AS housing_type,
	COUNT(*) AS total_applicants,
	SUM(TARGET) AS repayment_difficulties,
	ROUND(AVG(TARGET) * 100, 2) AS difficulty_rate
FROM applications_clean
GROUP BY NAME_HOUSING_TYPE
ORDER BY difficulty_rate DESC;

/*
 * Those living in a rented apartment were experiencing nearly twice the difficulty rate vs those living in an office apartment
 */

/*
 * Overall Difficulty Rates
 * 
 * Rented apartment = 12.31%
 * With parents = 11.7%
 * Municipal apartment = 8.54%
 * Co-op apartment = 7.93%
 * House / apartment = 7.8%
 * Office apartment = 6.57%
 */


/*
 * Quick correlation analysis
 * The following query returns a correlation coefficient for a number of variable pairs.
 */

--1. age vs employment duration = 0.35 - moderate. keep both variables.
--2. external credit score 1 vs 2 = 0.21 - weakly associated. May contribute distinct predictive information.
--3. external credit score 1 vs 3 = 0.19 - ditto
--4. external credit score 2 vs 3 = 0.11 - ditto
--5. credit income ratio vs annuity income ratio - 0.79 very strongly associated, possible multicollinearity. Both ratios have the same numerator and are both stronly related to loan size.
--6. annual income vs credit amount - 0.16 - weak linear association
--7. annual income vs annuity amount 0.19 - ditto

SELECT 
	CORR(age_years, employment_years) AS age_years_vs_employment_years,
	CORR(EXT_SOURCE_1, EXT_SOURCE_2) AS ext_src_1_vs_ext_src_2,
	CORR(EXT_SOURCE_1, EXT_SOURCE_3) AS ext_src_1_vs_ext_src_3,
	CORR(EXT_SOURCE_2, EXT_SOURCE_3) AS ext_src_2_vs_ext_src_3,
	CORR(credit_income_ratio, annuity_income_ratio) AS cir_vs_air,
	CORR(AMT_INCOME_TOTAL, AMT_CREDIT) AS income_vs_credit,
	CORR(AMT_INCOME_TOTAL, AMT_ANNUITY) AS income_vs_annuity
FROM applications_clean;



	
